const std = @import("std");
const cli = @import("cli.zig");
const out = @import("out.zig");
const value = @import("value.zig");
const filter = @import("filter.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");

const line_max = 1024;

const State = struct {
    allocator: std.mem.Allocator,
    proc: target.Process,
    ty: value.Type = .u32,
    results: ?scanner.Results = null,
};

pub fn run(opts: cli.Options) !void {
    const allocator = std.heap.page_allocator;
    var proc = try openTarget(allocator, opts);
    defer proc.deinit();

    var st = State{ .allocator = allocator, .proc = proc };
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

        if (std.mem.eql(u8, cmd, "exit") or std.mem.eql(u8, cmd, "quit")) break;

        if (std.mem.eql(u8, cmd, "help")) {
            printHelp();
        } else if (std.mem.eql(u8, cmd, "type")) {
            cmdType(&st, &it);
        } else if (std.mem.eql(u8, cmd, "scan")) {
            try cmdScan(allocator, &st, &it);
        } else if (std.mem.eql(u8, cmd, "next")) {
            try cmdNext(allocator, &st, &it);
        } else if (std.mem.eql(u8, cmd, "list")) {
            cmdList(&st);
        } else if (std.mem.eql(u8, cmd, "write")) {
            try cmdWrite(&st, &it);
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

fn cmdScan(allocator: std.mem.Allocator, st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    const vstr = it.next() orelse return out.writeErr("usage: scan <value>\n");
    const needle = value.parse(st.ty, vstr) catch return out.writeErr("bad value\n");
    if (st.results) |*r| r.deinit();
    st.results = null;
    st.results = scanner.firstScan(allocator, &st.proc, st.ty, needle) catch |err| {
        out.eprint("scan failed: {s}\n", .{@errorName(err)});
        return;
    };
    out.print("first scan: {d} results\n", .{st.results.?.count()});
}

fn cmdNext(allocator: std.mem.Allocator, st: *State, it: *std.mem.TokenIterator(u8, .any)) !void {
    if (st.results == null) return out.writeErr("run 'scan' first\n");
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

fn cmdList(st: *State) void {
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
        \\type <T>           set value type (u8..i64, f32, f64)
        \\scan <VALUE>       first scan for value
        \\next <CMP> [V]     next scan, CMP: eq ne gt lt ge le changed unchanged increased decreased
        \\list               show results
        \\write <ADDR> <V>   write value to address
        \\exit               quit
        \\
    );
}
