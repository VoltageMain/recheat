const std = @import("std");
const value = @import("value.zig");

pub const Compare = enum {
    eq,
    ne,
    gt,
    lt,
    ge,
    le,
    changed,
    unchanged,
    increased,
    decreased,
};

pub fn parseCompare(name: []const u8) ?Compare {
    const pairs = [_]struct { []const u8, Compare }{
        .{ "eq", .eq },               .{ "=", .eq },
        .{ "ne", .ne },               .{ "!=", .ne },
        .{ "gt", .gt },               .{ ">", .gt },
        .{ "lt", .lt },               .{ "<", .lt },
        .{ "ge", .ge },               .{ ">=", .ge },
        .{ "le", .le },               .{ "<=", .le },
        .{ "changed", .changed },     .{ "unchanged", .unchanged },
        .{ "increased", .increased }, .{ "decreased", .decreased },
    };
    for (pairs) |p| {
        if (std.mem.eql(u8, name, p[0])) return p[1];
    }
    return null;
}

pub fn needsOperand(cmp: Compare) bool {
    return switch (cmp) {
        .eq, .ne, .gt, .lt, .ge, .le => true,
        else => false,
    };
}

pub fn matches(cmp: Compare, old: value.Value, now: value.Value, operand: ?value.Value) bool {
    const a = old.asF64();
    const b = now.asF64();
    return switch (cmp) {
        .eq => operand != null and b == operand.?.asF64(),
        .ne => operand != null and b != operand.?.asF64(),
        .gt => operand != null and b > operand.?.asF64(),
        .lt => operand != null and b < operand.?.asF64(),
        .ge => operand != null and b >= operand.?.asF64(),
        .le => operand != null and b <= operand.?.asF64(),
        .changed => a != b,
        .unchanged => a == b,
        .increased => b > a,
        .decreased => b < a,
    };
}

test "eq" {
    const a = try value.parse(.u32, "100");
    const b = try value.parse(.u32, "100");
    const c = try value.parse(.u32, "99");
    try std.testing.expect(matches(.eq, a, b, a) == true);
    try std.testing.expect(matches(.eq, a, c, a) == false);
    try std.testing.expect(matches(.increased, a, c, null) == false);
    try std.testing.expect(matches(.increased, c, a, null) == true);
}
