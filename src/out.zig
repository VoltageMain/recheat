const std = @import("std");
const linux = std.os.linux;

pub fn writeFd(fd: linux.fd_t, bytes: []const u8) void {
    var off: usize = 0;
    while (off < bytes.len) {
        const rc = linux.write(fd, bytes.ptr + off, bytes.len - off);
        if (linux.errno(rc) != .SUCCESS or rc == 0) return;
        off += rc;
    }
}

pub fn writeOut(bytes: []const u8) void {
    writeFd(linux.STDOUT_FILENO, bytes);
}

pub fn writeErr(bytes: []const u8) void {
    writeFd(linux.STDERR_FILENO, bytes);
}

pub fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [8192]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch return;
    writeOut(s);
}

pub fn eprint(comptime fmt: []const u8, args: anytype) void {
    var buf: [8192]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch return;
    writeErr(s);
}
