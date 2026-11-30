const std = @import("std");
const value = @import("value.zig");
const target = @import("target.zig");
const freezer = @import("freezer.zig");

const SpinMutex = struct {
    inner: std.atomic.Mutex = .unlocked,

    fn lock(self: *SpinMutex) void {
        while (!self.inner.tryLock()) std.atomic.spinLoopHint();
    }

    fn unlock(self: *SpinMutex) void {
        self.inner.unlock();
    }
};

pub const Entry = struct {
    addr: u64,
    ty: value.Type,
    description: []u8 = &.{},
    frozen: bool = false,
    frozen_val: value.Value = undefined,
};

pub const List = struct {
    allocator: std.mem.Allocator,
    mutex: SpinMutex = .{},
    items: std.ArrayList(Entry) = .empty,
    pid: i32 = -1,
    z: ?*freezer.Handle = null,

    pub fn init(allocator: std.mem.Allocator) List {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *List) void {
        if (self.z) |h| h.stop();
        for (self.items.items) |e| self.allocator.free(e.description);
        self.items.deinit(self.allocator);
    }

    pub fn add(self: *List, addr: u64, ty: value.Type) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.items.items) |e| {
            if (e.addr == addr) return;
        }
        const desc = try self.allocator.alloc(u8, 0);
        try self.items.append(self.allocator, .{ .addr = addr, .ty = ty, .description = desc });
    }

    pub fn count(self: *List) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.items.items.len;
    }

    pub fn entry(self: *List, idx: usize) ?Entry {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return null;
        return self.items.items[idx];
    }

    pub fn freeze(self: *List, proc: *target.Process, idx: usize) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return error.OutOfRange;
        const e = &self.items.items[idx];
        if (e.ty.size() == 0) return error.BadType;
        var buf: [8]u8 = undefined;
        const n = proc.read(e.addr, buf[0..e.ty.size()]) catch return error.ReadFailed;
        if (n != e.ty.size()) return error.ReadFailed;
        @memcpy(e.frozen_val.bytes[0..n], buf[0..n]);
        e.frozen_val.ty = e.ty;
        e.frozen = true;
    }

    pub fn unfreeze(self: *List, idx: usize) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return;
        self.items.items[idx].frozen = false;
    }

    pub fn set(self: *List, proc: *target.Process, idx: usize, text: []const u8) !void {
        _ = proc;
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return error.OutOfRange;
        const e = &self.items.items[idx];
        if (e.ty.size() == 0) return error.BadType;
        e.frozen_val = value.parse(e.ty, text) catch return error.BadValue;
    }

    pub fn tick(self: *List, proc: *target.Process) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.items.items) |e| {
            if (!e.frozen or e.ty.size() == 0) continue;
            _ = proc.write(e.addr, e.frozen_val.toBytes()) catch continue;
        }
    }

    pub fn ensureFreezer(self: *List, pid: i32) !void {
        if (self.z != null) return;
        self.pid = pid;
        self.z = try freezer.start(self, pid);
    }

    pub const Iterator = struct {
        list: *List,
        idx: usize = 0,
        pub fn next(it: *Iterator) ?Entry {
            if (it.idx >= it.list.count()) return null;
            const e = it.list.entry(it.idx) orelse return null;
            it.idx += 1;
            return e;
        }
    };

    pub fn iterate(self: *List) Iterator {
        return .{ .list = self };
    }

    pub fn readValue(self: *List, idx: usize, proc: *target.Process) ?value.Value {
        const e = self.entry(idx) orelse return null;
        const n = e.ty.size();
        if (n == 0) return null;
        var buf: [8]u8 = undefined;
        const got = proc.read(e.addr, buf[0..n]) catch return null;
        if (got != n) return null;
        return value.fromBytes(e.ty, buf[0..n]);
    }
};
