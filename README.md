# recheat

A Cheat Engine alternative for Linux, in Zig. TUI by default, plain terminal when you want it.

Work in progress. Expect a moving interface.

## Status

`0.1.0`. First scan (memory search) works in CLI mode. Next/unknown scans,
address list, freezing and the TUI are on the way.

## Features

- Read process memory through `/proc/<pid>/mem`
- Attach by PID (`-p`) or by process name (`-n`)
- Value types: `u8 i8 u16 i16 u32 i32 u64 i64 f32 f64`
- First scan across writable regions, 1 MiB chunks
- TUI with English and Russian, or a headless CLI

## Build

Requires Zig 0.17.1. Linux x86-64.

```sh
zig build -Doptimize=ReleaseSafe
```

Tests:

```sh
zig build test
```

## Usage

```sh
# attach by pid
recheat -p 1234

# attach by process name
recheat -n mindustry

# first scan (headless)
recheat --cli -n mindustry --scan i32=100
recheat --cli -p 1234 --scan f32=3.5

# machine-readable
recheat --cli -p 1234 --scan i32=100 --json
```

Flags:

```
-p, --pid PID      attach to a process by PID
-n, --name NAME    attach to a process by name
--scan TYPE=VALUE  scan writable memory (e.g. i32=100)
--list             list the target
--cli              run without the TUI (plain terminal)
--tui              force the TUI (default)
-l, --lang LANG    interface language: en, ru
--json             machine-readable CLI output
-v, --version      show version
-h, --help         show help
```

`--lang` falls back to `RECHEAT_LANG`, then `LANG`. Default is `en`.

## Layout

```
src/main.zig       entry, flag dispatch
src/cli.zig        argument parsing
src/usage.zig      help text
src/i18n.zig       en/ru strings
src/out.zig        raw stdout/stderr
src/target.zig     process attach and memory read
src/regions.zig    /proc/<pid>/maps parser
src/value.zig      value types, parse, compare
src/scanner.zig    first scan
```

## Notes

Mindustry runs on the JVM. Heap objects live in anonymous writable mappings which
the scanner walks like any other process memory, but a garbage collection can move
them, so addresses found in one pass may be stale after the next GC. For stable
pointers prefer static/native values or rescan frequently.

## Limitations

- x86-64 Linux only
- Reading `/proc/<pid>/mem` needs ptrace permission: same user with a
  relaxed `ptrace_scope`, or `CAP_SYS_PTRACE`
- No next/unknown scan, address list, freeze or TUI panes yet

## License

MIT
