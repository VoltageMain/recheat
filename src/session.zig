const std = @import("std");
const cli = @import("cli.zig");
const out = @import("out.zig");
const value = @import("value.zig");
const filter = @import("filter.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");
const addresslist = @import("addresslist.zig");
const freezer = @import("freezer.zig");

const line_max = 1024;

const State = struct {
    allocator: std.mem.Allocator,
    proc: target.Process,
    ty: value.Type = .u32,
    results: ?scanner.Results = null,
    list: addresslist.List,
    freezer: ?freezer.Handle = null,
};

pub fn run(opts: cli.Options) !void {
    const allocator = std.heap.page_allocator;
    var proc = try openTarget(allocator, opts);
    defer proc.deinit();

    var list = addresslist.List.init(allocator);
    defer list.deinit();

    var st = State{ .allocator = allocator, .proc = proc, .list = list };
    defer {
        if (st.results) |*r| r.deinit();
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

        if (std.mem.eql(u8, cmd, "exit") or std.mem.eql(u8, cmd, "quit")) {
            if (st.freezer) |*f| f.stop();
            break;
        }

        if (std.mem.eql(u8, cmd, "help")) {
            printHelp();
        } else if (std.mem.eql(u8, cmd, "type")) {
            cmdType(&st, &it);
        } else if (std.mem.eql(u8, cmd, "scan")) {
            try cmdScan(allocator, &st, &it, .exact);
        } else if (std.mem.eql(u8, cmd, "unknown")) {
            try cmdScan(allocator, &st, &it, .snapshot);
        } else if (std.mem.eql(u8, cmd, "next")) {
            try cmdNext(allocator, &st, &it);
        } else if (std.mem.eql(u8, cmd, "results")) {
            cmdResults(&st);
        } else if (std.mem.eql(u8, cmd, "write")) {
            try cmdWrite(&st, &it);
        } else if (std.mem.eql(u8, cmd, "add")) {
            try cmdAdd(&st, &it);
        } else if (std.mem.eql(u8, cmd, "list")) {
            cmdList(&st);
        } else if (std.mem.eql(u8, cmd, "freeze")) {
            try cmdFreeze(&st, &it);
        } else if (std.mem.eql(u8, cmd, "unfreeze")) {
            try cmdUnfreeze(&st, &it);
        } else if (std.mem.eql(u8, cmd, "set")) {
            try cmdSet(&st, &it);
        } else if (std.mem.eql(u8, cmd, "tick")) {
            st.list.tick(&st.proc);
            out.writeOut("frozen values written\n");
        } else {
            out.writeErr("unknown command; try 'help'\n");
        }
    }
}

fn cmdType(st: *State, it: *std.mem.TokenIterator(u8, .any)) void {
    const t = it.next() orelse return out.writeErr("usage: type <T>\n");
    st.ty = value.Type.parse(t) orelse return out.writeErr("unknown type\n");
    out.print("type: {s}\n", .{st.ty.name()});
}

const ScanMode = enum { exact, snapshot };

fn cmdScan(
    allocator: std.mem.Allocator,
    st: *State,
    it: *std.mem.TokenIterator(u8, .any),
    mode: ScanMode,
) !void {
    if (st.results) |*r| r.deinit();
    st.results = null;

    switch (mode) {
        .exact => {
            const vstr = it.next() orelse return out.writeErr("usage: scan <value>\n");
            const needle = value.parse(st.ty, vstr) catch return out.writeErr("bad value\n");
            st.results = scanner.firstScan(allocator, &st.proc, st.ty, needle) catch |err| {
                out.eprint("scan failed: {s}\n", .{@errorName(err)});
                return;
            };
        },
        .snapshot => {
            st.results = scanner.snapshotScan(allocator, &st.proc, st.ty) catch |err| {
                out.eprint("unknown scan failed: {s}\n", .{@errorName(err)});
                return;
            };
        },
    }
    out.print("scan: {d} results\n", .{st.results.?.count()});
}

fn cmdNext(
    allocator: std.mem.Allocator,
    st: *State,
    it: *std.mem.TokenIterator(u8, .any),
) !void {
    if (st.results == null) return out.writeErr("run 'scan' or 'unknown' first\n");
    const cmp_name = it.next() orelse return out.writeErr("usage: next <cmp> [value]\n");
    const cmp = filter.parseCompare(cmp_name) orelse return out.writeErr("unknown compare\n");

    var operand: ?value.Value = null;
    if (filter.needsOperand(cmp)) {
        const vstr = it.next() orelse return out.writeErr("this compare needs a value\n");
        operand = value.parse(st.ty, vstr) catch return out.writeErr("bad value\n");
    }

    const new_results = scanner.nextScan(allocator, &st.proc, st.ty, &st.results.?, cmp, operand) catch |err| {
        out.eprint("next scan failed: {s}\n", .{@errorName(err)});
        return;
    };
    st.results.?.deinit();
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

fn cmdWrite(st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    const addr_s = it.next() orelse return out.writeErr("usage: write <addr> <value>\n");
    const val_s = it.next() orelse return out.writeErr("usage: write <addr> <value>\n");
    const addr = parseAddr(addr_s) orelse return out.writeErr("bad address\n");
    const v = value.parse(st.ty, val_s) catch return out.writeErr("bad value\n");
    var bytes: [8]u8 = undefined;
    value.toBytes(v, &bytes);
    _ = st.proc.write(addr, bytes[0..st.ty.size()]) catch return out.writeErr("write failed\n");
    out.print("wrote {s} to 0x{x}\n", .{ val_s, addr });
}

fn cmdAdd(st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    const which = it.next() orelse return out.writeErr("usage: add <addr|all>\n");
    if (std.mem.eql(u8, which, "all")) {
        if (st.results) |*r| {
            const lim = @min(r.count(), 4096);
            for (r.addrs.items[0..lim]) |addr| {
                st.list.add(addr, st.ty) catch continue;
            }
            out.print("added {d} addresses\n", .{lim});
        } else return out.writeErr("no results\n");
    } else {
        const addr = parseAddr(which) orelse return out.writeErr("bad address\n");
        try st.list.add(addr, st.ty);
        out.print("added 0x{x}\n", .{addr});
    }
}

fn cmdList(st: *State) void {
    out.print("address list: {d} entries\n", .{st.list.count()});
    var buf: [8]u8 = undefined;
    for (st.list.items.items, 0..) |e, i| {
        const cur = st.proc.read(e.addr, buf[0..e.ty.size()]) catch 0;
        const val_str = if (cur == e.ty.size()) fmtValue(e.ty, buf[0..e.ty.size()]) else "???";
        const fz = if (e.frozen) " [frozen]" else "";
        out.print("{d}: 0x{x} {s} {s}{s}\n", .{ i, e.addr, e.ty.name(), val_str, fz });
    }
}

fn cmdFreeze(st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    const idx_s = it.next() orelse return out.writeErr("usage: freeze <index>\n");
    const idx = std.fmt.parseInt(usize, idx_s, 10) catch return out.writeErr("bad index\n");
    try st.list.freeze(&st.proc, idx);
    if (st.freezer == null) {
        st.freezer = freezer.start(&st.list, st.proc.pid) catch |err| {
            out.eprint("freezer start failed: {s}\n", .{@errorName(err)});
            return;
        };
    }
    out.print("frozen {d}\n", .{idx});
}

fn cmdUnfreeze(st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    const idx_s = it.next() orelse return out.writeErr("usage: unfreeze <index>\n");
    const idx = std.fmt.parseInt(usize, idx_s, 10) catch return out.writeErr("bad index\n");
    try st.list.unfreeze(idx);
    out.print("unfrozen {d}\n", .{idx});
}

fn cmdSet(st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    const idx_s = it.next() orelse return out.writeErr("usage: set <index> <value>\n");
    const val_s = it.next() orelse return out.writeErr("usage: set <index> <value>\n");
    const idx = std.fmt.parseInt(usize, idx_s, 10) catch return out.writeErr("bad index\n");
    if (idx >= st.list.count()) return out.writeErr("out of range\n");
    const e = &st.list.items.items[idx];
    const v = value.parse(e.ty, val_s) catch return out.writeErr("bad value\n");
    var bytes: [8]u8 = undefined;
    value.toBytes(v, &bytes);
    _ = st.proc.write(e.addr, bytes[0..e.ty.size()]) catch return out.writeErr("write failed\n");
    if (e.frozen) e.frozen_val = v;
    out.print("set {d} = {s}\n", .{ idx, val_s });
}

var fmt_buf: [32]u8 = undefined;

fn fmtValue(ty: value.Type, bytes: []const u8) []const u8 {
    const v = value.fromBytes(ty, bytes);
    return switch (ty) {
        .u8 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.u8}) catch "?",
        .i8 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.i8}) catch "?",
        .u16 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.u16}) catch "?",
        .i16 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.i16}) catch "?",
        .u32 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.u32}) catch "?",
        .i32 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.i32}) catch "?",
        .u64 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.u64}) catch "?",
        .i64 => std.fmt.bufPrint(&fmt_buf, "{d}", .{v.i64}) catch "?",
        .f32 => std.fmt.bufPrint(&fmt_buf, "{d:.3}", .{v.f32}) catch "?",
        .f64 => std.fmt.bufPrint(&fmt_buf, "{d:.3}", .{v.f64}) catch "?",
    };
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
        \\type <T>             set value type (u8..i64, f32, f64)
        \\scan <VALUE>         first scan for exact value
        \\unknown              snapshot all values of the type
        \\next <CMP> [V]       next scan: eq ne gt lt ge le changed unchanged increased decreased
        \\results              show scan results
        \\write <ADDR> <V>     write value to address
        \\add <ADDR|all>       add address (or first results) to address list
        \\list                 show address list
        \\freeze <IDX>         freeze listed entry
        \\unfreeze <IDX>       unfreeze listed entry
        \\set <IDX> <V>        write value to listed entry (and its freeze)
        \\tick                 rewrite all frozen entries once
        \\exit                 quit
        \\
    );
}
