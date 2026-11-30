const std = @import("std");
const value = @import("value.zig");

pub const Op = enum {
    exact,
    not_equal,
    bigger,
    smaller,
    between,
    bigger_or_equal,
    smaller_or_equal,
    changed,
    unchanged,
    increased,
    decreased,
    value_bigger_than_prev,
    value_smaller_than_prev,
    rounded_bigger,
    rounded_smaller,
};

pub const Range = struct {
    from: value.Value,
    to: value.Value,
};

pub fn opNeedsValue(op: Op) bool {
    return switch (op) {
        .changed, .unchanged, .increased, .decreased, .value_bigger_than_prev, .value_smaller_than_prev, .rounded_bigger, .rounded_smaller => false,
        else => true,
    };
}

pub fn needsOperand(f: Filter) bool {
    return switch (f) {
        .change => |op| opNeedsValue(op),
        else => true,
    };
}

pub const Filter = union(enum) {
    exact: value.Value,
    value: struct { op: Op, v: value.Value },
    range: Range,
    change: Op,
};

pub fn parseOp(name: []const u8) ?Op {
    const names = [_][]const u8{
        "exact",                   "not_equal",       "bigger",           "smaller",
        "between",                 "bigger_or_equal", "smaller_or_equal", "changed",
        "unchanged",               "increased",       "decreased",        "value_bigger_than_prev",
        "value_smaller_than_prev", "rounded_bigger",  "rounded_smaller",
    };
    for (names, 0..) |n, idx| {
        if (std.mem.eql(u8, name, n)) return @fromBackingInt(@intCast(idx));
    }
    return null;
}

pub fn matchesValue(f: Filter, v: value.Value) bool {
    return switch (f) {
        .exact => |n| value.eql(n, v),
        .value => |vw| cmpValue(vw.op, v, vw.v),
        .range => |r| value.lessThan(r.to, v) and !value.lessThan(v, r.from),
        .change => false,
    };
}

pub fn cmpValue(op: Op, a: value.Value, b: value.Value) bool {
    return switch (op) {
        .exact => value.eql(a, b),
        .not_equal => !value.eql(a, b),
        .bigger => value.lessThan(b, a),
        .smaller => value.lessThan(a, b),
        .bigger_or_equal => value.eql(a, b) or value.lessThan(b, a),
        .smaller_or_equal => value.eql(a, b) or value.lessThan(a, b),
        .changed => !value.eql(a, b),
        .unchanged => value.eql(a, b),
        .increased => value.lessThan(b, a),
        .decreased => value.lessThan(a, b),
        .value_bigger_than_prev => value.lessThan(b, a),
        .value_smaller_than_prev => value.lessThan(a, b),
        .rounded_bigger => value.lessThan(b, a),
        .rounded_smaller => value.lessThan(a, b),
        .between => unreachable,
    };
}

test "bigger" {
    const a = try value.parse(.dword, "100");
    const b = try value.parse(.dword, "50");
    const c = try value.parse(.dword, "200");
    try std.testing.expect(cmpValue(.bigger, a, b));
    try std.testing.expect(!cmpValue(.bigger, a, c));
}
