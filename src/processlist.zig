const std = @import("std");
const linux = std.os.linux;

pub const Proc = struct {
    pid: i32,
    comm: []u8,
};

pub fn list(allocator: std.mem.Allocator) !std.ArrayList(Proc) {
    var out = std.ArrayList(Proc).empty;
    errdefer {
        for (out.items) |p| allocator.free(p.comm);
        out.deinit(allocator);
    }

    const rc = linux.openat(linux.AT.FDCWD, "/proc", .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return out;
    const dir_fd: linux.fd_t = @intCast(rc);
    defer _ = linux.close(dir_fd);

    var buf: [4096]u8 align(8) = undefined;
    while (true) {
        const n = linux.getdents64(dir_fd, &buf, buf.len);
        if (linux.errno(n) != .SUCCESS) break;
        if (n == 0) break;
        var off: usize = 0;
        while (off + 19 <= n) {
            const reclen = std.mem.readInt(u16, buf[off + 16 ..][0..2], .little);
            if (reclen == 0 or off + reclen > n) break;
            const entry = std.mem.sliceTo(buf[off + 19 .. off + reclen], 0);
            off += reclen;
            if (!isNumeric(entry)) continue;
            const pid = std.fmt.parseInt(i32, entry, 10) catch continue;
            const comm = readComm(allocator, pid) orelse continue;
            const trimmed = std.mem.trimEnd(u8, comm, "\n");
            const owned = allocator.dupe(u8, trimmed) catch {
                allocator.free(comm);
                continue;
            };
            allocator.free(comm);
            out.append(allocator, .{ .pid = pid, .comm = owned }) catch {
                allocator.free(owned);
                continue;
            };
        }
    }
    return out;
}

fn readComm(allocator: std.mem.Allocator, pid: i32) ?[]u8 {
    var path_buf: [64]u8 = std.mem.zeroes([64]u8);
    const p = std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "/proc/{d}/comm", .{pid}) catch return null;
    path_buf[p.len] = 0;
    const z: [*:0]const u8 = @ptrCast(&path_buf);

    const fd_rc = linux.openat(linux.AT.FDCWD, z, .{ .ACCMODE = .RDONLY }, 0);
    if (linux.errno(fd_rc) != .SUCCESS) return null;
    const fd: linux.fd_t = @intCast(fd_rc);
    defer _ = linux.close(fd);

    var data = std.ArrayList(u8).empty;
    var tmp: [256]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &tmp, tmp.len);
        if (linux.errno(n) != .SUCCESS) break;
        if (n == 0) break;
        data.appendSlice(allocator, tmp[0..n]) catch {
            data.deinit(allocator);
            return null;
        };
    }
    return data.toOwnedSlice(allocator) catch {
        data.deinit(allocator);
        return null;
    };
}

fn isNumeric(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (c < '0' or c > '9') return false;
    return true;
}
