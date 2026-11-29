const std = @import("std");
const linux = std.os.linux;

pub const Process = struct {
    allocator: std.mem.Allocator,
    pid: i32,
    mem_fd: linux.fd_t = -1,

    pub fn byPid(allocator: std.mem.Allocator, pid: i32) !Process {
        if (pid <= 0) return error.NoSuchProcess;
        if (readProcFile(allocator, pid, "comm") == null) return error.NoSuchProcess;
        return .{ .allocator = allocator, .pid = pid };
    }

    pub fn byName(allocator: std.mem.Allocator, name: []const u8) !Process {
        const pid = try findPidByName(allocator, name);
        return .{ .allocator = allocator, .pid = pid };
    }

    pub fn deinit(self: *Process) void {
        if (self.mem_fd >= 0) {
            _ = linux.close(self.mem_fd);
            self.mem_fd = -1;
        }
    }

    pub fn read(self: *Process, addr: u64, buf: []u8) !usize {
        if (buf.len == 0) return 0;
        if (self.mem_fd < 0) self.openMem();
        if (self.mem_fd >= 0) {
            const len = @min(buf.len, cmax);
            const rc = linux.pread(self.mem_fd, buf.ptr, len, @intCast(addr));
            if (linux.errno(rc) == .SUCCESS and rc > 0) return rc;
        }
        return error.ReadFailed;
    }

    pub fn write(self: *Process, addr: u64, buf: []const u8) !usize {
        if (buf.len == 0) return 0;
        if (self.mem_fd < 0) self.openMem();
        if (self.mem_fd < 0) return error.WriteFailed;
        const len = @min(buf.len, cmax);
        const rc = linux.pwrite(self.mem_fd, buf.ptr, len, @intCast(addr));
        if (linux.errno(rc) == .SUCCESS and rc > 0) return rc;
        return error.WriteFailed;
    }

    fn openMem(self: *Process) void {
        var path: [64]u8 = std.mem.zeroes([64]u8);
        const p = std.fmt.bufPrint(path[0..63], "/proc/{d}/mem", .{self.pid}) catch return;
        path[p.len] = 0;
        const z: [*:0]const u8 = @ptrCast(&path);
        const rc = linux.openat(linux.AT.FDCWD, z, .{ .ACCMODE = .RDWR }, 0);
        if (linux.errno(rc) == .SUCCESS) self.mem_fd = @intCast(rc);
    }
};

const cmax: usize = 0x7ffff000;

fn findPidByName(allocator: std.mem.Allocator, name: []const u8) !i32 {
    const rc = linux.openat(linux.AT.FDCWD, "/proc", .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return error.NoSuchProcess;
    const dir_fd: linux.fd_t = @intCast(rc);
    defer _ = linux.close(dir_fd);

    var buf: [4096]u8 align(8) = undefined;
    while (true) {
        const n = linux.getdents64(dir_fd, &buf, buf.len);
        if (linux.errno(n) != .SUCCESS) return error.NoSuchProcess;
        if (n == 0) break;
        var off: usize = 0;
        while (off + 19 <= n) {
            const reclen = std.mem.readInt(u16, buf[off + 16 ..][0..2], .little);
            if (reclen == 0 or off + reclen > n) break;
            const entry = std.mem.sliceTo(buf[off + 19 .. off + reclen], 0);
            off += reclen;
            if (!isNumeric(entry)) continue;
            const pid = std.fmt.parseInt(i32, entry, 10) catch continue;
            const comm = readProcFile(allocator, pid, "comm") orelse continue;
            defer allocator.free(comm);
            const trimmed = std.mem.trim(u8, comm, " \t\r\n");
            if (std.mem.eql(u8, trimmed, name)) return pid;
        }
    }
    return error.NoSuchProcess;
}

fn readProcFile(allocator: std.mem.Allocator, pid: i32, what: []const u8) ?[]u8 {
    var path_buf: [64]u8 = std.mem.zeroes([64]u8);
    const path = std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "/proc/{d}/{s}", .{ pid, what }) catch return null;
    path_buf[path.len] = 0;
    const z: [*:0]const u8 = @ptrCast(&path_buf);

    const fd_rc = linux.openat(linux.AT.FDCWD, z, .{ .ACCMODE = .RDONLY }, 0);
    if (linux.errno(fd_rc) != .SUCCESS) return null;
    const fd: linux.fd_t = @intCast(fd_rc);
    defer _ = linux.close(fd);

    var out = std.ArrayList(u8).empty;
    var tmp: [256]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &tmp, tmp.len);
        if (linux.errno(n) != .SUCCESS) break;
        if (n == 0) break;
        out.appendSlice(allocator, tmp[0..n]) catch {
            out.deinit(allocator);
            return null;
        };
    }
    return out.toOwnedSlice(allocator) catch {
        out.deinit(allocator);
        return null;
    };
}

fn isNumeric(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| {
        if (c < '0' or c > '9') return false;
    }
    return true;
}
