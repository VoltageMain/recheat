# recheat

A Cheat Engine alternative for Linux, in Zig. TUI by default, plain terminal when you want it.

Work in progress. Expect a moving interface.

## Status

`0.1.0`. First/next scan, read and write work in interactive CLI mode.
Address list, freezing and the TUI are on the way.

## Features

- Read and write process memory through `/proc/<pid>/mem`
- Attach by PID (`-p`) or by process name (`-n`)
- Value types: `u8 i8 u16 i16 u32 i32 u64 i64 f32 f64`
- First scan across writable regions, 1 MiB chunks
- Next scan filters: eq ne gt lt ge le changed unchanged increased decreased
- Interactive session with `scan`, `next`, `list`, `write`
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
```

Flags:

```
-p, --pid PID      attach to a process by PID
-n, --name NAME    attach to a process by name
--cli              run without the TUI (plain terminal)
--tui              force the TUI (default)
-l, --lang LANG    interface language: en, ru
--json             machine-readable CLI output
-v, --version      show version
-h, --help         show help
```

`--lang` falls back to `RECHEAT_LANG`, then `LANG`. Default is `en`.

### Session

With `--cli` and a target, recheat reads commands from stdin:

```
type i32          set value type (u8..i64, f32, f64)
scan 100          first scan for value
next eq 50        next scan: eq ne gt lt ge le changed unchanged increased decreased
next decreased    next scan without operand
list              show results (first 64)
write 0x404020 999   write value to address
exit              quit
```

## Layout

```
src/main.zig       entry, flag dispatch
src/cli.zig        argument parsing
src/usage.zig      help text
src/i18n.zig       en/ru strings
src/out.zig        raw stdout/stderr
src/target.zig     process attach, memory read/write
src/regions.zig    /proc/<pid>/maps parser
src/value.zig      value types, parse, compare
src/filter.zig     next scan compares
src/scanner.zig    first and next scan
src/session.zig    interactive CLI session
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
- No unknown scan, address list, freeze or TUI panes yet

## License

MIT
