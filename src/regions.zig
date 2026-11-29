const std = @import("std");
const linux = std.os.linux;

pub const Region = struct {
    start: u64,
    end: u64,
    offset: u64,
    perms: u8,
    path: []const u8,

    pub fn isReadable(self: Region) bool {
        return (self.perms & 1) != 0;
    }

    pub fn isWritable(self: Region) bool {
        return (self.perms & 2) != 0;
    }

    pub fn isExecutable(self: Region) bool {
        return (self.perms & 4) != 0;
    }
};

pub const List = struct {
    allocator: std.mem.Allocator,
    data: []u8,
    regions: std.ArrayList(Region),

    pub fn load(allocator: std.mem.Allocator, pid: i32) !List {
        var buf: [64]u8 = undefined;
        const path = try std.fmt.bufPrint(&buf, "/proc/{d}/maps", .{pid});
        const data = try readAll(allocator, path);
        errdefer allocator.free(data);

        var regions = std.ArrayList(Region).empty;
        errdefer regions.deinit(allocator);

        var lines = std.mem.splitScalar(u8, data, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const r = parseLine(line) orelse continue;
            try regions.append(allocator, r);
        }
        return .{ .allocator = allocator, .data = data, .regions = regions };
    }

    pub fn deinit(self: *List) void {
        self.regions.deinit(self.allocator);
        self.allocator.free(self.data);
        self.* = undefined;
    }
};

fn parseLine(line: []const u8) ?Region {
    var fields = std.mem.tokenizeAny(u8, line, " \t");
    const range = fields.next() orelse return null;
    const perms_s = fields.next() orelse return null;
    const offset_s = fields.next() orelse return null;
    const dash = std.mem.indexOfScalar(u8, range, '-') orelse return null;

    const start = std.fmt.parseInt(u64, range[0..dash], 16) catch return null;
    const end = std.fmt.parseInt(u64, range[dash + 1 ..], 16) catch return null;
    const offset = std.fmt.parseInt(u64, offset_s, 16) catch return null;

    var c: u8 = 0;
    if (perms_s.len >= 3) {
        if (perms_s[0] == 'r') c |= 1;
        if (perms_s[1] == 'w') c |= 2;
        if (perms_s[2] == 'x') c |= 4;
    }
    const path = std.mem.trim(u8, fields.rest(), " \t");
    return .{ .start = start, .end = end, .offset = offset, .perms = c, .path = path };
}

fn readAll(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    var z_buf: [std.fs.max_path_bytes]u8 = undefined;
    if (path.len >= z_buf.len) return error.NameTooLong;
    @memcpy(z_buf[0..path.len], path);
    z_buf[path.len] = 0;
    const z: [*:0]const u8 = @ptrCast(&z_buf);

    const rc = linux.openat(linux.AT.FDCWD, z, .{ .ACCMODE = .RDONLY }, 0);
    if (linux.errno(rc) != .SUCCESS) return error.OpenFailed;
    const fd: linux.fd_t = @intCast(rc);
    defer _ = linux.close(fd);

    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);

    var tmp: [4096]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &tmp, tmp.len);
        if (linux.errno(n) != .SUCCESS) return error.ReadFailed;
        if (n == 0) break;
        try out.appendSlice(allocator, tmp[0..n]);
    }
    return out.toOwnedSlice(allocator);
}
