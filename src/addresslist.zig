const std = @import("std");
const value = @import("value.zig");
const target = @import("target.zig");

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
    frozen: bool = false,
    frozen_val: value.Value = undefined,
};

pub const List = struct {
    allocator: std.mem.Allocator,
    mutex: SpinMutex = .{},
    items: std.ArrayList(Entry),

    pub fn init(allocator: std.mem.Allocator) List {
        return .{ .allocator = allocator, .items = std.ArrayList(Entry).empty };
    }

    pub fn deinit(self: *List) void {
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn add(self: *List, addr: u64, ty: value.Type) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.items.items) |e| {
            if (e.addr == addr and e.ty == ty) return;
        }
        try self.items.append(self.allocator, .{ .addr = addr, .ty = ty });
    }

    pub fn entry(self: *List, idx: usize) ?Entry {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return null;
        return self.items.items[idx];
    }

    pub fn count(self: *List) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.items.items.len;
    }

    pub fn setValue(self: *List, idx: usize, v: value.Value) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return error.OutOfRange;
        const e = &self.items.items[idx];
        var buf: [8]u8 = undefined;
        value.toBytes(v, &buf);
        e.frozen_val = v;
    }

    pub fn freeze(self: *List, proc: *target.Process, idx: usize) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return error.OutOfRange;
        const e = &self.items.items[idx];
        var buf: [8]u8 = undefined;
        const n = proc.read(e.addr, buf[0..e.ty.size()]) catch return error.ReadFailed;
        if (n != e.ty.size()) return error.ReadFailed;
        e.frozen_val = value.fromBytes(e.ty, buf[0..e.ty.size()]);
        e.frozen = true;
    }

    pub fn unfreeze(self: *List, idx: usize) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (idx >= self.items.items.len) return error.OutOfRange;
        self.items.items[idx].frozen = false;
    }

    pub fn tick(self: *List, proc: *target.Process) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.items.items) |e| {
            if (!e.frozen) continue;
            var buf: [8]u8 = undefined;
            value.toBytes(e.frozen_val, &buf);
            _ = proc.write(e.addr, buf[0..e.ty.size()]) catch continue;
        }
    }
};
