const std = @import("std");
const out = @import("out.zig");

pub const version = "0.1.0";

pub const Mode = enum { tui, cli };

pub const Options = struct {
    mode: Mode = .tui,
    lang: ?[]const u8 = null,
    pid: ?i32 = null,
    name: ?[]const u8 = null,
    json: bool = false,
    help: bool = false,
    version: bool = false,
};

pub const ParseError = error{
    MissingPid,
    MissingName,
    MissingLang,
    InvalidPid,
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
        } else if (std.mem.eql(u8, arg, "--lang=")) {
            opts.lang = std.mem.span(args[i])["--lang=".len..];
        } else {
            return error.UnknownArg;
        }
    }
    return opts;
}
