const std = @import("std");

pub const Type = enum {
    u8,
    i8,
    u16,
    i16,
    u32,
    i32,
    u64,
    i64,
    f32,
    f64,

    pub fn size(self: Type) usize {
        return switch (self) {
            .u8, .i8 => 1,
            .u16, .i16 => 2,
            .u32, .i32, .f32 => 4,
            .u64, .i64, .f64 => 8,
        };
    }

    pub fn name(self: Type) []const u8 {
        return switch (self) {
            .u8 => "u8",
            .i8 => "i8",
            .u16 => "u16",
            .i16 => "i16",
            .u32 => "u32",
            .i32 => "i32",
            .u64 => "u64",
            .i64 => "i64",
            .f32 => "f32",
            .f64 => "f64",
        };
    }

    pub fn parse(name_in: []const u8) ?Type {
        const names = [_][]const u8{ "u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64", "f32", "f64" };
        for (names, 0..) |n, idx| {
            if (std.mem.eql(u8, name_in, n)) return @fromBackingInt(@intCast(idx));
        }
        return null;
    }

    pub fn isFloat(self: Type) bool {
        return self == .f32 or self == .f64;
    }
};

pub const Value = union(Type) {
    u8: u8,
    i8: i8,
    u16: u16,
    i16: i16,
    u32: u32,
    i32: i32,
    u64: u64,
    i64: i64,
    f32: f32,
    f64: f64,

    pub fn asF64(self: Value) f64 {
        return switch (self) {
            inline else => |x| {
                const T = @TypeOf(x);
                if (T == f32) return @floatCast(x);
                if (T == f64) return x;
                return @floatFromInt(x);
            },
        };
    }
};

pub fn parse(t: Type, text: []const u8) !Value {
    return switch (t) {
        .u8 => .{ .u8 = try std.fmt.parseInt(u8, text, 10) },
        .i8 => .{ .i8 = try std.fmt.parseInt(i8, text, 10) },
        .u16 => .{ .u16 = try std.fmt.parseInt(u16, text, 10) },
        .i16 => .{ .i16 = try std.fmt.parseInt(i16, text, 10) },
        .u32 => .{ .u32 = try std.fmt.parseInt(u32, text, 10) },
        .i32 => .{ .i32 = try std.fmt.parseInt(i32, text, 10) },
        .u64 => .{ .u64 = try std.fmt.parseInt(u64, text, 10) },
        .i64 => .{ .i64 = try std.fmt.parseInt(i64, text, 10) },
        .f32 => .{ .f32 = try std.fmt.parseFloat(f32, text) },
        .f64 => .{ .f64 = try std.fmt.parseFloat(f64, text) },
    };
}

pub fn fromBytes(t: Type, bytes: []const u8) Value {
    return switch (t) {
        .u8 => .{ .u8 = bytes[0] },
        .i8 => .{ .i8 = std.mem.readInt(i8, bytes[0..1], .little) },
        .u16 => .{ .u16 = std.mem.readInt(u16, bytes[0..2], .little) },
        .i16 => .{ .i16 = std.mem.readInt(i16, bytes[0..2], .little) },
        .u32 => .{ .u32 = std.mem.readInt(u32, bytes[0..4], .little) },
        .i32 => .{ .i32 = std.mem.readInt(i32, bytes[0..4], .little) },
        .u64 => .{ .u64 = std.mem.readInt(u64, bytes[0..8], .little) },
        .i64 => .{ .i64 = std.mem.readInt(i64, bytes[0..8], .little) },
        .f32 => .{ .f32 = @bitCast(std.mem.readInt(u32, bytes[0..4], .little)) },
        .f64 => .{ .f64 = @bitCast(std.mem.readInt(u64, bytes[0..8], .little)) },
    };
}

pub fn toBytes(v: Value, buf: []u8) void {
    switch (v) {
        .u8 => |x| buf[0] = x,
        .i8 => |x| buf[0] = @bitCast(x),
        .u16 => |x| std.mem.writeInt(u16, buf[0..2], x, .little),
        .i16 => |x| std.mem.writeInt(i16, buf[0..2], x, .little),
        .u32 => |x| std.mem.writeInt(u32, buf[0..4], x, .little),
        .i32 => |x| std.mem.writeInt(i32, buf[0..4], x, .little),
        .u64 => |x| std.mem.writeInt(u64, buf[0..8], x, .little),
        .i64 => |x| std.mem.writeInt(i64, buf[0..8], x, .little),
        .f32 => |x| std.mem.writeInt(u32, buf[0..4], @bitCast(x), .little),
        .f64 => |x| std.mem.writeInt(u64, buf[0..8], @bitCast(x), .little),
    }
}

pub fn lessThan(a: Value, b: Value) bool {
    return a.asF64() < b.asF64();
}

pub fn equals(a: Value, b: Value) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        inline else => |x, tag| x == @field(b, @tagName(tag)),
    };
}

pub fn matches(t: Type, bytes: []const u8, needle: Value) bool {
    const got = fromBytes(t, bytes);
    if (t.isFloat()) {
        const a = got.asF64();
        const b = needle.asF64();
        const diff = @abs(a - b);
        const scale = @max(@abs(a), @abs(b));
        return diff <= 1e-4 * @max(scale, 1.0);
    }
    return switch (t) {
        .u8 => got.u8 == needle.u8,
        .i8 => got.i8 == needle.i8,
        .u16 => got.u16 == needle.u16,
        .i16 => got.i16 == needle.i16,
        .u32 => got.u32 == needle.u32,
        .i32 => got.i32 == needle.i32,
        .u64 => got.u64 == needle.u64,
        .i64 => got.i64 == needle.i64,
        else => unreachable,
    };
}
