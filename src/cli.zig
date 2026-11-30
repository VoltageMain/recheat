const std = @import("std");
const out = @import("out.zig");

pub const version = @import("version.zig").string;

pub const Mode = enum { tui, cli };

pub const Scan = struct {
    type: []const u8,
    value: []const u8,
};

pub const Options = struct {
    mode: Mode = .tui,
    lang: ?[]const u8 = null,
    pid: ?i32 = null,
    name: ?[]const u8 = null,
    json: bool = false,
    help: bool = false,
    version: bool = false,
    list: bool = false,
    scan: ?Scan = null,
    next: ?Scan = null,
    write: ?Scan = null,
};

pub const ParseError = error{
    MissingPid,
    MissingName,
    MissingLang,
    MissingScan,
    MissingNext,
    MissingWrite,
    InvalidPid,
    InvalidScan,
    InvalidNext,
    InvalidWrite,
    UnknownArg,
};

pub fn parse(args: []const [*:0]const u8) ParseError!Options {
    var opts = Options{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = std.mem.span(args[i]);
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            opts.help = true;
        } else if (std.mem.eql(u8, arg, "-v") or std.mem.eql(u8, arg, "--version")) {
            opts.version = true;
        } else if (std.mem.eql(u8, arg, "--cli")) {
            opts.mode = .cli;
        } else if (std.mem.eql(u8, arg, "--tui")) {
            opts.mode = .tui;
        } else if (std.mem.eql(u8, arg, "--json")) {
            opts.json = true;
        } else if (std.mem.eql(u8, arg, "--list")) {
            opts.list = true;
            opts.mode = .cli;
        } else if (std.mem.eql(u8, arg, "-p") or std.mem.eql(u8, arg, "--pid")) {
            i += 1;
            if (i >= args.len) return error.MissingPid;
            opts.pid = std.fmt.parseInt(i32, std.mem.span(args[i]), 10) catch return error.InvalidPid;
        } else if (std.mem.eql(u8, arg, "-n") or std.mem.eql(u8, arg, "--name")) {
            i += 1;
            if (i >= args.len) return error.MissingName;
            opts.name = std.mem.span(args[i]);
        } else if (std.mem.eql(u8, arg, "-l") or std.mem.eql(u8, arg, "--lang")) {
            i += 1;
            if (i >= args.len) return error.MissingLang;
            opts.lang = std.mem.span(args[i]);
        } else if (std.mem.eql(u8, arg, "--scan")) {
            i += 1;
            if (i >= args.len) return error.MissingScan;
            opts.scan = parseSpec(std.mem.span(args[i])) orelse return error.InvalidScan;
            opts.mode = .cli;
        } else if (std.mem.eql(u8, arg, "--next")) {
            i += 1;
            if (i >= args.len) return error.MissingNext;
            opts.next = parseSpec(std.mem.span(args[i])) orelse return error.InvalidNext;
            opts.mode = .cli;
        } else if (std.mem.eql(u8, arg, "--write")) {
            i += 1;
            if (i >= args.len) return error.MissingWrite;
            opts.write = parseSpec(std.mem.span(args[i])) orelse return error.InvalidWrite;
            opts.mode = .cli;
        } else {
            return error.UnknownArg;
        }
    }
    return opts;
}

fn parseSpec(spec: []const u8) ?Scan {
    const eq = std.mem.indexOfScalar(u8, spec, '=') orelse return null;
    if (eq == 0 or eq + 1 >= spec.len) return null;
    return .{ .type = spec[0..eq], .value = spec[eq + 1 ..] };
}
