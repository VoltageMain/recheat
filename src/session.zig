const std = @import("std");
const cli = @import("cli.zig");
const out = @import("out.zig");
const value = @import("value.zig");
const filter = @import("filter.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");
const addresslist = @import("addresslist.zig");

const line_max = 1024;

const State = struct {
    allocator: std.mem.Allocator,
    proc: target.Process,
    ty: value.Type = .dword,
    results: ?scanner.Results = null,
    list: addresslist.List,
};

pub fn run(opts: cli.Options) !void {
    const allocator = std.heap.page_allocator;
    var proc = try openTarget(allocator, opts);
    defer proc.deinit();

    var st = State{
        .allocator = allocator,
        .proc = proc,
        .list = addresslist.List.init(allocator),
    };
    defer {
        if (st.results) |*r| r.deinit();
        st.list.deinit();
    }

    out.writeOut("recheat session, 'help' for commands, 'exit' to quit\n");

    var line_buf: [line_max]u8 = undefined;
    while (true) {
        out.writeOut("recheat> ");
        const line = readLine(&line_buf) orelse break;
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) continue;

        var it = std.mem.tokenizeAny(u8, trimmed, " ");
        const cmd = it.next() orelse continue;

        if (std.mem.eql(u8, cmd, "exit") or std.mem.eql(u8, cmd, "quit")) break;

        dispatch(allocator, &st, cmd, &it);
    }
    out.writeOut("\n");
}

fn dispatch(allocator: std.mem.Allocator, st: *State, cmd: []const u8, it: *std.mem.TokenIterator(u8, .any)) void {
    if (std.mem.eql(u8, cmd, "help")) {
        printHelp();
    } else if (std.mem.eql(u8, cmd, "type")) {
        const t = it.next() orelse return out.writeErr("usage: type <byte|word|dword|qword|float|double|string>\n");
        st.ty = value.Type.fromName(t) orelse return out.writeErr("unknown type\n");
        out.print("type: {s}\n", .{t});
    } else if (std.mem.eql(u8, cmd, "scan")) {
        cmdScan(allocator, st, it, false);
    } else if (std.mem.eql(u8, cmd, "unknown")) {
        cmdScan(allocator, st, it, true);
    } else if (std.mem.eql(u8, cmd, "next")) {
        cmdNext(allocator, st, it);
    } else if (std.mem.eql(u8, cmd, "results")) {
        cmdResults(st);
    } else if (std.mem.eql(u8, cmd, "write")) {
        cmdWrite(st, it);
    } else if (std.mem.eql(u8, cmd, "add")) {
        cmdAdd(st, it);
    } else if (std.mem.eql(u8, cmd, "list")) {
        cmdList(st);
    } else if (std.mem.eql(u8, cmd, "freeze")) {
        cmdFreeze(st, it);
    } else if (std.mem.eql(u8, cmd, "set")) {
        cmdSet(st, it);
    } else {
        out.writeErr("unknown command; try 'help'\n");
    }
}

fn cmdScan(allocator: std.mem.Allocator, st: *State, it: *std.mem.TokenIterator(u8, .any), snapshot: bool) void {
    if (st.results) |*r| r.deinit();
    st.results = null;

    if (snapshot) {
        st.results = scanner.snapshotScan(allocator, &st.proc, st.ty) catch |err| {
            out.eprint("unknown scan failed: {s}\n", .{@errorName(err)});
            return;
        };
    } else {
        const vstr = it.next() orelse return out.writeErr("usage: scan <value>\n");
        if (st.ty.kind == .string) {
            st.results = scanner.firstScanString(allocator, &st.proc, vstr) catch |err| {
                out.eprint("scan failed: {s}\n", .{@errorName(err)});
                return;
            };
        } else {
            const needle = value.parse(st.ty, vstr) catch return out.writeErr("bad value\n");
            st.results = scanner.firstScan(allocator, &st.proc, st.ty, needle) catch |err| {
                out.eprint("scan failed: {s}\n", .{@errorName(err)});
                return;
            };
        }
    }
    out.print("scan: {d} results\n", .{st.results.?.count()});
}

fn cmdNext(allocator: std.mem.Allocator, st: *State, it: *std.mem.TokenIterator(u8, .any)) void {
    const prev = if (st.results) |*r| r else return out.writeErr("run 'scan' or 'unknown' first\n");
    const op_name = it.next() orelse return out.writeErr("usage: next <op> [value]\n");
    const op = filter.parseOp(op_name) orelse return out.writeErr("unknown op\n");

    var f: filter.Filter = undefined;
    if (!filter.needsOperand(.{ .change = op })) {
        f = .{ .change = op };
    } else if (op == .between) {
        const a = it.next() orelse return out.writeErr("between needs from and to\n");
        const b = it.next() orelse return out.writeErr("between needs from and to\n");
        f = .{ .range = .{
            .from = value.parse(st.ty, a) catch return out.writeErr("bad range\n"),
            .to = value.parse(st.ty, b) catch return out.writeErr("bad range\n"),
        } };
    } else {
        const vstr = it.next() orelse return out.writeErr("op needs a value\n");
        const v = value.parse(st.ty, vstr) catch return out.writeErr("bad value\n");
        f = .{ .value = .{ .op = op, .v = v } };
    }

    const new_results = scanner.nextScan(allocator, &st.proc, prev.*, f) catch |err| {
        out.eprint("next scan failed: {s}\n", .{@errorName(err)});
        return;
    };
    prev.deinit();
    st.results = new_results;
    out.print("next scan: {d} results\n", .{st.results.?.count()});
}

fn cmdResults(st: *State) void {
    if (st.results) |*r| {
        const lim = @min(r.count(), 64);
        for (r.addrs.items[0..lim]) |addr| out.print("{x:0>16}\n", .{addr});
        if (r.count() > lim) out.print("... {d} more\n", .{r.count() - lim});
    } else {
        out.writeErr("no results; run 'scan'\n");
    }
}

fn cmdWrite(st: *State, it: *std.mem.TokenIterator(u8, .any)) void {
    const addr_s = it.next() orelse return out.writeErr("usage: write <addr> <value>\n");
    const val_s = it.next() orelse return out.writeErr("usage: write <addr> <value>\n");
    const addr = parseAddr(addr_s) orelse return out.writeErr("bad address\n");
    const v = value.parse(st.ty, val_s) catch return out.writeErr("bad value\n");
    if (v.ty.kind == .string) return out.writeErr("bad value\n");
    _ = st.proc.write(addr, v.toBytes()) catch return out.writeErr("write failed\n");
    out.print("wrote {s} to 0x{x}\n", .{ val_s, addr });
}

fn cmdAdd(st: *State, it: *std.mem.TokenIterator(u8, .any)) void {
    const which = it.next() orelse return out.writeErr("usage: add <addr|all>\n");
    if (std.mem.eql(u8, which, "all")) {
        if (st.results) |r| {
            const lim = @min(r.count(), 4096);
            for (r.addrs.items[0..lim]) |addr| st.list.add(addr, r.val_type) catch continue;
            out.print("added {d} addresses\n", .{lim});
        } else out.writeErr("no results\n");
    } else {
        const addr = parseAddr(which) orelse return out.writeErr("bad address\n");
        st.list.add(addr, st.ty) catch return out.writeErr("add failed\n");
        out.print("added 0x{x}\n", .{addr});
    }
}

fn cmdList(st: *State) void {
    out.print("address list: {d} entries\n", .{st.list.count()});
    var i: usize = 0;
    while (i < st.list.count()) : (i += 1) {
        const e = st.list.entry(i) orelse continue;
        var tmp: [8]u8 = undefined;
        const cur = st.proc.read(e.addr, tmp[0..e.ty.size()]) catch 0;
        var vbuf: [32]u8 = undefined;
        const vs: []const u8 = if (cur == e.ty.size())
            value.format(.{ .ty = e.ty, .bytes = tmp }, &vbuf)
        else
            "?";
        const fz = if (e.frozen) " [frozen]" else "";
        out.print("{d}: 0x{x} {s}{s}\n", .{ i, e.addr, vs, fz });
    }
}

fn cmdFreeze(st: *State, it: *std.mem.TokenIterator(u8, .any)) void {
    const idx_s = it.next() orelse return out.writeErr("usage: freeze <index>\n");
    const idx = std.fmt.parseInt(usize, idx_s, 10) catch return out.writeErr("bad index\n");
    st.list.freeze(&st.proc, idx) catch return out.writeErr("freeze failed\n");
    st.list.ensureFreezer(st.proc.pid) catch |err| {
        out.eprint("freezer failed: {s}\n", .{@errorName(err)});
        return;
    };
    out.print("frozen {d}\n", .{idx});
}

fn cmdSet(st: *State, it: *std.mem.TokenIterator(u8, .any)) void {
    const idx_s = it.next() orelse return out.writeErr("usage: set <index> <value>\n");
    const val_s = it.next() orelse return out.writeErr("usage: set <index> <value>\n");
    const idx = std.fmt.parseInt(usize, idx_s, 10) catch return out.writeErr("bad index\n");
    st.list.set(&st.proc, idx, val_s) catch return out.writeErr("set failed\n");
    out.print("set {d} = {s}\n", .{ idx, val_s });
}

fn openTarget(allocator: std.mem.Allocator, opts: cli.Options) !target.Process {
    if (opts.pid) |pid| return target.Process.byPid(allocator, pid);
    if (opts.name) |name| return target.Process.byName(allocator, name);
    return error.NoTarget;
}

fn readLine(buf: []u8) ?[]u8 {
    var i: usize = 0;
    while (i < buf.len) {
        var b: [1]u8 = undefined;
        const n = std.os.linux.read(std.os.linux.STDIN_FILENO, &b, 1);
        if (std.os.linux.errno(n) != .SUCCESS or n == 0) {
            if (i == 0) return null;
            break;
        }
        if (b[0] == '\n') return buf[0..i];
        buf[i] = b[0];
        i += 1;
    }
    if (i == 0) return null;
    return buf[0..i];
}

fn parseAddr(s: []const u8) ?u64 {
    if (std.mem.startsWith(u8, s, "0x")) return std.fmt.parseInt(u64, s[2..], 16) catch null;
    return std.fmt.parseInt(u64, s, 10) catch null;
}

fn printHelp() void {
    out.writeOut(
        \\type <T>             byte word dword qword float double string
        \\scan <VALUE>         first scan for exact value
        \\unknown              snapshot values, then filter with next
        \\next <OP> [V..]      exact not_equal bigger smaller between bigger_or_equal
        \\                     smaller_or_equal changed unchanged increased decreased
        \\results              show scan results
        \\write <ADDR> <V>     write value to address
        \\add <ADDR|all>       add address (or results) to address list
        \\list                 show address list
        \\freeze <IDX>         freeze listed entry (background)
        \\set <IDX> <V>        write value to listed entry
        \\exit                 quit
        \\
    );
}
