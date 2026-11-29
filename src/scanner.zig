const std = @import("std");
const value = @import("value.zig");
const regions = @import("regions.zig");
const target = @import("target.zig");

const chunk_size = 1 << 20;
const max_results = 4 * 1024 * 1024;

pub const Results = struct {
    allocator: std.mem.Allocator,
    addrs: std.ArrayList(u64),

    pub fn init(allocator: std.mem.Allocator) Results {
        return .{ .allocator = allocator, .addrs = std.ArrayList(u64).empty };
    }

    pub fn deinit(self: *Results) void {
        self.addrs.deinit(self.allocator);
        self.* = undefined;
    }
};

pub fn firstScan(
    allocator: std.mem.Allocator,
    proc: *target.Process,
    val_type: value.Type,
    needle: value.Value,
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
        if (results.addrs.items.len >= max_results) break;

        var addr = region.start;
        while (addr + size <= region.end) {
            const len = @min(chunk_size, region.end - addr);
            const n = proc.read(addr, chunk[0..len]) catch break;
            if (n < size) break;

            var off: usize = 0;
            while (off + size <= n) : (off += 1) {
                if (results.addrs.items.len >= max_results) return results;
                const bytes = chunk[off .. off + size];
                if (value.matches(val_type, bytes, needle)) {
                    try results.addrs.append(allocator, addr + off);
                }
            }
            addr += n;
        }
    }
    return results;
}
