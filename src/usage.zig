const out = @import("out.zig");
const i18n = @import("i18n.zig");
const cli = @import("cli.zig");

pub fn print(lang: i18n.Lang) void {
    out.print("{s}\n", .{i18n.tr(lang, .usage_title)});
    out.print("version: {s}\n\n", .{cli.version});
    out.print("{s}\n", .{i18n.tr(lang, .usage_body)});
    out.writeOut(
        \\       recheat (attach) -p PID [options]
        \\
        \\options:
        \\  -p, --pid PID      attach to a process by PID
        \\  -n, --name NAME    attach to a process by name
        \\  --scan TYPE=VALUE  scan writable memory (e.g. i32=100/1)
        \\  --list             list the target
        \\  --cli              run without the TUI (plain terminal)
        \\  --tui              force the TUI (default)
        \\  -l, --lang LANG    interface language: en, ru
        \\  --json             machine-readable CLI output
        \\  -v, --version      show version
        \\  -h, --help         show this help
        \\
    );
}
