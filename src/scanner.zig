const std = @import("std");
const value = @import("value.zig");
const filter = @import("filter.zig");
const regions = @import("regions.zig");
const target = @import("target.zig");

const chunk_size = 1 << 20;
const max_results = 4 * 1024 * 1024;

pub const Results = struct {
    allocator: std.mem.Allocator,
    addrs: std.ArrayList(u64),
    prev: std.ArrayList(value.Value),

    pub fn init(allocator: std.mem.Allocator) Results {
        return .{
            .allocator = allocator,
            .addrs = std.ArrayList(u64).empty,
            .prev = std.ArrayList(value.Value).empty,
        };
    }

    pub fn deinit(self: *Results) void {
        self.addrs.deinit(self.allocator);
        self.prev.deinit(self.allocator);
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

    var results = Results.init(allocator);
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
                    .exact => |needle| {
                        if (value.matches(val_type, bytes, needle)) {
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
    val_type: value.Type,
    prev: *Results,
    cmp: filter.Compare,
    operand: ?value.Value,
) !Results {
    var results = Results.init(allocator);
    errdefer results.deinit();

    const size = val_type.size();
    var buf: [8]u8 = undefined;

    for (prev.addrs.items, prev.prev.items) |addr, old_val| {
        const got = proc.read(addr, buf[0..size]) catch continue;
        if (got != size) continue;
        const now = value.fromBytes(val_type, buf[0..size]);

        const keep = if (filter.needsOperand(cmp))
            (if (operand) |op| filter.matches(cmp, old_val, now, op) else false)
        else
            filter.matches(cmp, old_val, now, null);

        if (!keep) continue;
        try results.addrs.append(allocator, addr);
        try results.prev.append(allocator, now);
    }
    return results;
}
