const std = @import("std");

pub const Lang = enum { en, ru };

pub const Key = enum {
    usage_title,
    usage_body,
};

pub fn resolve(name: ?[]const u8) Lang {
    const chosen = name orelse return .en;
    if (std.mem.startsWith(u8, chosen, "ru")) return .ru;
    return .en;
}

pub fn tr(lang: Lang, key: Key) []const u8 {
    return switch (lang) {
        .en => enTable(key),
        .ru => ruTable(key),
    };
}

fn enTable(key: Key) []const u8 {
    return switch (key) {
        .usage_title => "recheat - Cheat Engine alternative for Linux",
        .usage_body => "usage: recheat [options]",
    };
}

fn ruTable(key: Key) []const u8 {
    return switch (key) {
        .usage_title => "recheat - аналог Cheat Engine для Linux",
        .usage_body => "использование: recheat [опции]",
    };
}
