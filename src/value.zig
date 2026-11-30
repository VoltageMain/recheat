const std = @import("std");

pub const Kind = enum {
    byte,
    word,
    dword,
    qword,
    float,
    double,
    string,
};

pub const Type = struct {
    kind: Kind,
    signed: bool = false,

    pub const byte_: Type = .{ .kind = .byte };
    pub const word: Type = .{ .kind = .word };
    pub const dword: Type = .{ .kind = .dword };
    pub const qword: Type = .{ .kind = .qword };
    pub const float: Type = .{ .kind = .float };
    pub const double: Type = .{ .kind = .double };
    pub const string: Type = .{ .kind = .string };

    pub fn fromName(name_in: []const u8) ?Type {
        if (std.mem.eql(u8, name_in, "byte")) return .byte_;
        if (std.mem.eql(u8, name_in, "word")) return .word;
        if (std.mem.eql(u8, name_in, "dword")) return .dword;
        if (std.mem.eql(u8, name_in, "qword")) return .qword;
        if (std.mem.eql(u8, name_in, "float")) return .float;
        if (std.mem.eql(u8, name_in, "double")) return .double;
        if (std.mem.eql(u8, name_in, "string")) return .string;
        return null;
    }

    pub fn isFloat(self: Type) bool {
        return self.kind == .float or self.kind == .double;
    }

    pub fn isInt(self: Type) bool {
        return switch (self.kind) {
            .byte, .word, .dword, .qword => true,
            else => false,
        };
    }

    pub fn size(self: Type) usize {
        return switch (self.kind) {
            .byte => 1,
            .word => 2,
            .dword => 4,
            .qword => 8,
            .float => 4,
            .double => 8,
            .string => 0,
        };
    }

    pub fn width(self: Type) u8 {
        return switch (self.kind) {
            .byte => 8,
            .word => 16,
            .dword, .float => 32,
            .qword, .double => 64,
            .string => 0,
        };
    }
};

pub const Value = struct {
    ty: Type,
    bytes: [8]u8 = @splat(0),

    pub fn toBytes(self: Value) []const u8 {
        return self.bytes[0..self.ty.size()];
    }

    pub fn asF64(self: Value) f64 {
        return switch (self.ty.kind) {
            .float => @as(f32, @bitCast(std.mem.readInt(u32, self.bytes[0..4], .little))),
            .double => @bitCast(std.mem.readInt(u64, self.bytes[0..8], .little)),
            else => if (self.ty.signed) @floatFromInt(self.asI64()) else @floatFromInt(self.asU64()),
        };
    }

    pub fn asU64(self: Value) u64 {
        return switch (self.ty.kind) {
            .byte => self.bytes[0],
            .word => std.mem.readInt(u16, self.bytes[0..2], .little),
            .dword => std.mem.readInt(u32, self.bytes[0..4], .little),
            .qword => std.mem.readInt(u64, self.bytes[0..8], .little),
            else => 0,
        };
    }

    pub fn asI64(self: Value) i64 {
        return switch (self.ty.kind) {
            .byte => @as(i8, @bitCast(self.bytes[0])),
            .word => std.mem.readInt(i16, self.bytes[0..2], .little),
            .dword => std.mem.readInt(i32, self.bytes[0..4], .little),
            .qword => std.mem.readInt(i64, self.bytes[0..8], .little),
            else => 0,
        };
    }
};

pub fn parse(t: Type, text: []const u8) !Value {
    var v = Value{ .ty = t };
    switch (t.kind) {
        .byte => try parseInt(t.signed, 8, text, &v),
        .word => try parseInt(t.signed, 16, text, &v),
        .dword => try parseInt(t.signed, 32, text, &v),
        .qword => try parseInt(t.signed, 64, text, &v),
        .float => std.mem.writeInt(u32, v.bytes[0..4], @bitCast(try std.fmt.parseFloat(f32, text)), .little),
        .double => std.mem.writeInt(u64, v.bytes[0..8], @bitCast(try std.fmt.parseFloat(f64, text)), .little),
        .string => return error.StringNotNumeric,
    }
    return v;
}

fn parseInt(signed: bool, bits: u16, text: []const u8, v: *Value) !void {
    if (signed) {
        const s = try std.fmt.parseInt(i64, text, 10);
        writeSigned(bits, s, &v.bytes);
    } else {
        const u = try std.fmt.parseInt(u64, text, 10);
        writeUnsigned(bits, u, &v.bytes);
    }
}

fn writeUnsigned(bits: u16, x: u64, bytes: *[8]u8) void {
    switch (bits) {
        8 => bytes[0] = @truncate(x),
        16 => std.mem.writeInt(u16, bytes[0..2], @truncate(x), .little),
        32 => std.mem.writeInt(u32, bytes[0..4], @truncate(x), .little),
        64 => std.mem.writeInt(u64, bytes[0..8], x, .little),
        else => unreachable,
    }
}

fn writeSigned(bits: u16, x: i64, bytes: *[8]u8) void {
    switch (bits) {
        8 => bytes[0] = @bitCast(@as(i8, @truncate(x))),
        16 => std.mem.writeInt(i16, bytes[0..2], @truncate(x), .little),
        32 => std.mem.writeInt(i32, bytes[0..4], @truncate(x), .little),
        64 => std.mem.writeInt(i64, bytes[0..8], x, .little),
        else => unreachable,
    }
}

pub fn fromBytes(t: Type, src: []const u8) Value {
    var v = Value{ .ty = t };
    const n = t.size();
    @memcpy(v.bytes[0..n], src[0..n]);
    return v;
}





pub fn eql(a: Value, b: Value) bool {
    const n = a.ty.size();
    if (n == 0 or n != b.ty.size()) return false;
    if (a.ty.isFloat()) return approxEq(a.asF64(), b.asF64());
    if (a.ty.signed and b.ty.signed) return a.asI64() == b.asI64();
    if (!a.ty.signed and !b.ty.signed) return a.asU64() == b.asU64();
    return a.asF64() == b.asF64();
}

pub fn lessThan(a: Value, b: Value) bool {
    if (a.ty.isFloat() or b.ty.isFloat()) return a.asF64() < b.asF64();
    return a.asI64() < b.asI64();
}

pub fn approxEq(x: f64, y: f64) bool {
    if (std.math.isNan(x) or std.math.isNan(y)) return false;
    if (x == y) return true;
    const diff = @abs(x - y);
    const scale = @max(@abs(x), @abs(y));
    return diff <= 1e-4 * @max(scale, 1.0);
}

pub fn matches(t: Type, raw: []const u8, needle: Value) bool {
    if (t.kind == .string) return matchesString(raw, needle.bytes[0..needle.ty.size()]);
    return eql(fromBytes(t, raw), needle);
}

fn matchesString(hay: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return false;
    return std.mem.indexOf(u8, hay, needle) != null;
}

pub fn format(v: Value, buf: []u8) []const u8 {
    return switch (v.ty.kind) {
        .float => std.fmt.bufPrint(buf, "{d:.4}", .{v.asF64()}) catch "?",
        .double => std.fmt.bufPrint(buf, "{d:.6}", .{v.asF64()}) catch "?",
        .string => buf[0..0],
        else => if (v.ty.signed)
            (std.fmt.bufPrint(buf, "{d}", .{v.asI64()}) catch "?")
        else
            (std.fmt.bufPrint(buf, "{d}", .{v.asU64()}) catch "?"),
    };
}

test "parse dword" {
    const v = try parse(.dword, "1234");
    try std.testing.expectEqual(@as(u64, 1234), v.asU64());
}

test "signed byte" {
    const t = Type{ .kind = .byte, .signed = true };
    const v = try parse(t, "-5");
    try std.testing.expectEqual(@as(i64, -5), v.asI64());
}

test "float roundtrip" {
    const v = try parse(.float, "3.5");
    try std.testing.expect(approxEq(v.asF64(), 3.5));
}
