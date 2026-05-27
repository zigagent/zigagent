const std = @import("std");
const c = @cImport({
    @cInclude("stdio.h");
    @cInclude("stdlib.h");
    @cInclude("string.h");
});

pub const HttpResponse = struct {
    status: u16,
    body: []const u8,
    ok: bool,
};

fn readStream(stream: *c.FILE, allocator: std.mem.Allocator) ![]u8 {
    var buf = std.array_list.Managed(u8).init(allocator);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = c.fread(&chunk, 1, chunk.len, stream);
        if (n == 0) break;
        try buf.appendSlice(chunk[0..n]);
    }
    return buf.toOwnedSlice();
}

fn appendFormat(list: *std.array_list.Managed(u8), allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
    const s = try std.fmt.allocPrint(allocator, fmt, args);
    defer allocator.free(s);
    try list.appendSlice(s);
}

pub fn postStreaming(
    allocator: std.mem.Allocator,
    url: []const u8,
    headers: []const [2][]const u8,
    body: []const u8,
    _: u32,
    _: *const fn (chunk: []const u8) void,
) !HttpResponse {
    var cmd = std.array_list.Managed(u8).init(allocator);
    defer cmd.deinit();

    try appendFormat(&cmd, allocator, "curl -s -S -X POST", .{});

    for (headers) |h| {
        try appendFormat(&cmd, allocator, " -H '{s}: {s}'", .{ h[0], h[1] });
    }

    const body_escaped = try std.mem.replaceOwned(u8, allocator, body, "'", "'\\''");
    defer allocator.free(body_escaped);
    try appendFormat(&cmd, allocator, " -d '{s}'", .{body_escaped});

    try appendFormat(&cmd, allocator, " '{s}'", .{url});

    const cmd_str = try cmd.toOwnedSlice();
    defer allocator.free(cmd_str);

    const stream = c.popen(cmd_str.ptr, "r") orelse return error.CurlFailed;
    defer _ = c.pclose(stream);

    const response_body = try readStream(stream, allocator);

    return HttpResponse{
        .status = 200,
        .body = response_body,
        .ok = response_body.len > 0,
    };
}

pub fn post(
    allocator: std.mem.Allocator,
    url: []const u8,
    headers: []const [2][]const u8,
    body: []const u8,
    timeout_ms: u32,
) !HttpResponse {
    return postStreaming(allocator, url, headers, body, timeout_ms, struct {
        fn cb(_: []const u8) void {}
    }.cb);
}

pub fn get(
    allocator: std.mem.Allocator,
    url: []const u8,
    headers: []const [2][]const u8,
    _: u32,
) !HttpResponse {
    var cmd = std.array_list.Managed(u8).init(allocator);
    defer cmd.deinit();

    try appendFormat(&cmd, allocator, "curl -s -S", .{});
    for (headers) |h| {
        try appendFormat(&cmd, allocator, " -H '{s}: {s}'", .{ h[0], h[1] });
    }
    try appendFormat(&cmd, allocator, " '{s}'", .{url});

    const cmd_str = try cmd.toOwnedSlice();
    defer allocator.free(cmd_str);

    const stream = c.popen(cmd_str.ptr, "r") orelse return error.CurlFailed;
    defer _ = c.pclose(stream);

    const response_body = try readStream(stream, allocator);

    return HttpResponse{
        .status = 200,
        .body = response_body,
        .ok = response_body.len > 0,
    };
}
