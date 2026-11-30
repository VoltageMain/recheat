const std = @import("std");
const linux = std.os.linux;
const target = @import("target.zig");
const addresslist = @import("addresslist.zig");

const interval_ns: isize = 40 * std.time.ns_per_ms;

const Freezer = struct {
    list: *addresslist.List,
    pid: i32,
    stop: std.atomic.Value(bool),

    fn loopArgs(self: *Freezer) void {
        self.loop();
    }

    fn loop(self: *Freezer) void {
        var proc = target.Process{
            .allocator = std.heap.page_allocator,
            .pid = self.pid,
        };
        defer proc.deinit();

        var ts: linux.timespec = .{ .sec = 0, .nsec = interval_ns };
        while (!self.stop.load(.acquire)) {
            self.list.tick(&proc);
            _ = linux.nanosleep(&ts, null);
        }
    }
};

pub const Handle = struct {
    ctx: *Freezer,
    thread: std.Thread,

    pub fn stop(self: *Handle) void {
        self.ctx.stop.store(true, .release);
        self.thread.join();
        std.heap.page_allocator.destroy(self.ctx);
        std.heap.page_allocator.destroy(self);
    }
};

pub fn start(list: *addresslist.List, pid: i32) !*Handle {
    const ctx = try std.heap.page_allocator.create(Freezer);
    errdefer std.heap.page_allocator.destroy(ctx);
    ctx.* = .{
        .list = list,
        .pid = pid,
        .stop = std.atomic.Value(bool).init(false),
    };
    const thread = try std.Thread.spawn(.{}, Freezer.loopArgs, .{ctx});
    const handle = try std.heap.page_allocator.create(Handle);
    handle.* = .{ .ctx = ctx, .thread = thread };
    return handle;
}
