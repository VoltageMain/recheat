const std = @import("std");
const linux = std.os.linux;
const cli = @import("cli.zig");
const out = @import("out.zig");
const i18n = @import("i18n.zig");
const usage = @import("usage.zig");
const value = @import("value.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");
const session = @import("session.zig");
const ui = @import("ui.zig");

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

    if (opts.mode == .cli) {
        if (opts.pid == null and opts.name == null) {
            out.eprint("recheat: --cli needs -p PID or -n NAME\n", .{});
            return;
        }
        try session.run(opts);
    } else {
        try ui.run(lang);
    }
}

fn envLang(environ: std.process.Environ) ?[]const u8 {
    for (environ.block.view().slice) |entry| {
        const s = std.mem.span(entry);
        if (std.mem.startsWith(u8, s, "RECHEAT_LANG=")) return s["RECHEAT_LANG=".len..];
        if (std.mem.startsWith(u8, s, "LANG=")) return s["LANG=".len..];
    }
    return null;
}
