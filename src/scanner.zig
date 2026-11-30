const std = @import("std");
const value = @import("value.zig");
const filter = @import("filter.zig");
const regions = @import("regions.zig");
const target = @import("target.zig");

const chunk_size = 1 << 20;
const max_results = 4 * 1024 * 1024;

pub const Results = struct {
    allocator: std.mem.Allocator,
    val_type: value.Type,
    addrs: std.ArrayList(u64),
    prev: std.ArrayList(value.Value),
    string_needle: ?[]u8 = null,

    pub fn init(allocator: std.mem.Allocator, val_type: value.Type) Results {
        return .{
            .allocator = allocator,
            .val_type = val_type,
            .addrs = std.ArrayList(u64).empty,
            .prev = std.ArrayList(value.Value).empty,
        };
    }

    pub fn deinit(self: *Results) void {
        self.addrs.deinit(self.allocator);
        self.prev.deinit(self.allocator);
        if (self.string_needle) |s| self.allocator.free(s);
        self.* = undefined;
    }

    pub fn count(self: Results) usize {
        return self.addrs.items.len;
    }
};

pub fn firstScan(
    allocator: std.mem.Allocator,
    proc: *target.Process,
    val_type: value.Type,
    needle: value.Value,
) !Results {
    return scan(allocator, proc, val_type, .{ .exact = needle });
}

pub fn snapshotScan(
    allocator: std.mem.Allocator,
    proc: *target.Process,
    val_type: value.Type,
) !Results {
    return scan(allocator, proc, val_type, .all);
}

const Mode = union(enum) {
    all,
    exact: value.Value,
};

fn scan(
    allocator: std.mem.Allocator,
    proc: *target.Process,
    val_type: value.Type,
    mode: Mode,
) !Results {
    var map_list = try regions.List.load(allocator, proc.pid);
    defer map_list.deinit();

    var results = Results.init(allocator, val_type);
    errdefer results.deinit();

    const size = val_type.size();
    const chunk = try allocator.alloc(u8, chunk_size);
    defer allocator.free(chunk);

    for (map_list.regions.items) |region| {
        if (!region.isWritable()) continue;
        if (region.end <= region.start) continue;
        if (results.count() >= max_results) break;

        var addr = region.start;
        while (addr + size <= region.end) {
            const len = @min(chunk_size, region.end - addr);
            const n = proc.read(addr, chunk[0..len]) catch break;
            if (n < size) break;

            var off: usize = 0;
            while (off + size <= n) : (off += 1) {
                if (results.count() >= max_results) return results;
                const bytes = chunk[off .. off + size];
                switch (mode) {
                    .all => {
                        try results.addrs.append(allocator, addr + off);
                        try results.prev.append(allocator, value.fromBytes(val_type, bytes));
                    },
                    .exact => |nd| {
                        if (value.matches(val_type, bytes, nd)) {
                            try results.addrs.append(allocator, addr + off);
                            try results.prev.append(allocator, value.fromBytes(val_type, bytes));
                        }
                    },
                }
            }
            addr += n;
        }
    }
    return results;
}

pub fn nextScan(
    allocator: std.mem.Allocator,
    proc: *target.Process,
    prev: Results,
    f: filter.Filter,
) !Results {
    var results = Results.init(allocator, prev.val_type);
    errdefer results.deinit();

    const size = prev.val_type.size();
    if (size == 0) return results;
    var buf: [8]u8 = undefined;

    for (prev.addrs.items, prev.prev.items) |addr, old_val| {
        const got = proc.read(addr, buf[0..size]) catch continue;
        if (got != size) continue;
        const now = value.fromBytes(prev.val_type, buf[0..size]);

        const keep = switch (f) {
            .exact => |n| value.eql(now, n),
            .value => |vw| compare(vw.op, old_val, now),
            .range => |r| value.lessThan(r.to, now) and !value.lessThan(now, r.from),
            .change => |op| compare(op, old_val, now),
        };
        if (!keep) continue;
        try results.addrs.append(allocator, addr);
        try results.prev.append(allocator, now);
    }
    return results;
}

fn compare(op: filter.Op, old: value.Value, now: value.Value) bool {
    const gt = value.lessThan(old, now);
    const lt = value.lessThan(now, old);
    const eq = value.eql(old, now);
    return switch (op) {
        .exact => eq,
        .not_equal => !eq,
        .bigger => gt,
        .smaller => lt,
        .bigger_or_equal => gt or eq,
        .smaller_or_equal => lt or eq,
        .changed => !eq,
        .unchanged => eq,
        .increased => gt,
        .decreased => lt,
        .value_bigger_than_prev => gt,
        .value_smaller_than_prev => lt,
        .rounded_bigger => gt,
        .rounded_smaller => lt,
        .between => unreachable,
    };
}

pub fn firstScanString(
    allocator: std.mem.Allocator,
    proc: *target.Process,
    needle: []const u8,
) !Results {
    if (needle.len == 0) return error.EmptyNeedle;

    const val_type = value.Type{ .kind = .string };
    var results = Results.init(allocator, val_type);
    errdefer results.deinit();
    results.string_needle = try allocator.dupe(u8, needle);

    var map_list = try regions.List.load(allocator, proc.pid);
    defer map_list.deinit();

    const chunk = try allocator.alloc(u8, chunk_size);
    defer allocator.free(chunk);

    for (map_list.regions.items) |region| {
        if (!region.isWritable()) continue;
        if (region.end <= region.start) continue;
        if (results.count() >= max_results) break;

        var addr = region.start;
        while (addr < region.end) {
            const len = @min(chunk_size, region.end - addr);
            const n = proc.read(addr, chunk[0..len]) catch break;
            if (n == 0) break;

            var off: usize = 0;
            while (off + needle.len <= n) : (off += 1) {
                if (results.count() >= max_results) return results;
                if (std.mem.eql(u8, chunk[off .. off + needle.len], needle)) {
                    try results.addrs.append(allocator, addr + off);
                }
            }
            addr += n;
        }
    }
    return results;
}
