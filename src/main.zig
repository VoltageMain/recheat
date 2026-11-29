const std = @import("std");
const cli = @import("cli.zig");
const out = @import("out.zig");
const i18n = @import("i18n.zig");
const usage = @import("usage.zig");
const value = @import("value.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");

pub fn main(init: std.process.Init.Minimal) !void {
    const args = init.args.vector;

    const opts = cli.parse(args) catch |err| {
        out.eprint("recheat: {s}\n", .{@errorName(err)});
        out.eprint("try 'recheat --help'\n", .{});
        return;
    };

    const lang = i18n.resolve(opts.lang orelse envLang(init.environ));

    if (opts.version) {
        out.print("recheat {s}\n", .{cli.version});
        return;
    }
    if (opts.help) {
        usage.print(lang);
        return;
    }

    if (opts.scan) |scan| {
        try runScan(init, opts, scan);
    } else if (opts.mode == .cli and (opts.pid != null or opts.name != null)) {
        try runList(init, opts);
    }
}

fn runList(init: std.process.Init.Minimal, opts: cli.Options) !void {
    _ = init;
    const allocator = std.heap.page_allocator;
    var proc = try openTarget(allocator, opts);
    defer proc.deinit();
    out.print("pid {d}\n", .{proc.pid});
}

fn runScan(init: std.process.Init.Minimal, opts: cli.Options, scan: cli.Scan) !void {
    _ = init;
    const allocator = std.heap.page_allocator;
    var proc = try openTarget(allocator, opts);
    defer proc.deinit();

    const ty = value.Type.parse(scan.type) orelse {
        out.eprint("recheat: invalid type '{s}'\n", .{scan.type});
        return;
    };
    const needle = value.parse(ty, scan.value) catch {
        out.eprint("recheat: invalid value '{s}'\n", .{scan.value});
        return;
    };

    var results = try scanner.firstScan(allocator, &proc, ty, needle);
    defer results.deinit();

    if (opts.json) {
        out.print("{{\"pid\":{d},\"type\":\"{s}\",\"count\":{d}}}\n", .{ proc.pid, ty.name(), results.addrs.items.len });
    } else {
        for (results.addrs.items) |addr| out.print("{x:0>16}\n", .{addr});
        out.print("{d} results\n", .{results.addrs.items.len});
    }
}

fn openTarget(allocator: std.mem.Allocator, opts: cli.Options) !target.Process {
    if (opts.pid) |pid| return target.Process.byPid(allocator, pid);
    if (opts.name) |name| return target.Process.byName(allocator, name);
    return error.NoTarget;
}

fn envLang(environ: std.process.Environ) ?[]const u8 {
    for (environ.block.view().slice) |entry| {
        const s = std.mem.span(entry);
        if (std.mem.startsWith(u8, s, "RECHEAT_LANG=")) return s["RECHEAT_LANG=".len..];
        if (std.mem.startsWith(u8, s, "LANG=")) return s["LANG=".len..];
    }
    return null;
}
