const std = @import("std");
const c = @cImport({
    @cInclude("stdio.h");
    @cInclude("fcntl.h");
    @cInclude("unistd.h");
    @cInclude("sys/stat.h");
});

pub const File = struct {
    ptr: *c.FILE,

    pub fn openRead(path: []const u8) !File {
        const path_z = try std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{path});
        defer std.heap.page_allocator.free(path_z);
        const f = c.fopen(path_z, "r") orelse return error.FileNotFound;
        return .{ .ptr = f };
    }

    pub fn openWrite(path: []const u8) !File {
        const path_z = try std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{path});
        defer std.heap.page_allocator.free(path_z);
        const f = c.fopen(path_z, "w") orelse return error.CannotWrite;
        return .{ .ptr = f };
    }

    pub fn close(self: File) void {
        _ = c.fclose(self.ptr);
    }

    pub fn readAll(self: File, allocator: std.mem.Allocator) ![]u8 {
        var buf = std.array_list.Managed(u8).init(allocator);
        var chunk: [4096]u8 = undefined;
        while (true) {
            const n = c.fread(&chunk, 1, chunk.len, self.ptr);
            if (n == 0) break;
            try buf.appendSlice(chunk[0..n]);
        }
        return buf.toOwnedSlice();
    }

    pub fn writeAll(self: File, data: []const u8) !void {
        const n = c.fwrite(data.ptr, 1, data.len, self.ptr);
        if (n != data.len) return error.WriteFailed;
    }
};

pub fn readFile(path: []const u8, allocator: std.mem.Allocator) ![]u8 {
    const f = try File.openRead(path);
    defer f.close();
    return f.readAll(allocator);
}

pub fn writeFile(path: []const u8, content: []const u8) !void {
    const f = try File.openWrite(path);
    defer f.close();
    try f.writeAll(content);
}

pub fn ensureDir(path: []const u8) !void {
    const path_z = try std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{path});
    defer std.heap.page_allocator.free(path_z);
    _ = c.mkdir(path_z, @as(u16, 0o755));
}

pub fn dirExists(path: []const u8) bool {
    const path_z = std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{path}) catch return false;
    defer std.heap.page_allocator.free(path_z);
    var stat_buf: c.struct_stat = undefined;
    return c.stat(path_z, &stat_buf) == 0 and (stat_buf.st_mode & c.S_IFMT) == c.S_IFDIR;
}

pub fn fileExists(path: []const u8) bool {
    const path_z = std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{path}) catch return false;
    defer std.heap.page_allocator.free(path_z);
    var stat_buf: c.struct_stat = undefined;
    return c.stat(path_z, &stat_buf) == 0 and (stat_buf.st_mode & c.S_IFMT) == c.S_IFREG;
}

pub fn deleteFile(path: []const u8) !void {
    const path_z = try std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{path});
    defer std.heap.page_allocator.free(path_z);
    if (c.unlink(path_z) != 0) return error.DeleteFailed;
}
