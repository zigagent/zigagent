const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const io = @import("io_compat.zig");

const Message = types.Message;
const ToolCall = types.ToolCall;
const Role = types.Role;

fn messageToJson(msg: *const Message, allocator: std.mem.Allocator) !json.Value {
    var obj: json.ObjectMap = .{};
    const StringContext = std.array_hash_map.StringContext;
    try obj.putContext(allocator, "role", json.Value{ .string = msg.role.toString() }, StringContext{});

    if (msg.content) |c| {
        try obj.putContext(allocator, "content", json.Value{ .string = c }, StringContext{});
    }

    if (msg.tool_calls) |tcs| {
        var arr = std.array_list.Managed(json.Value).init(allocator);
        for (tcs) |tc| {
            var func_obj: json.ObjectMap = .{};
            try func_obj.putContext(allocator, "name", json.Value{ .string = tc.function.name }, StringContext{});
            try func_obj.putContext(allocator, "arguments", json.Value{ .string = tc.function.arguments }, StringContext{});

            var tc_obj: json.ObjectMap = .{};
            try tc_obj.putContext(allocator, "id", json.Value{ .string = tc.id }, StringContext{});
            try tc_obj.putContext(allocator, "type", json.Value{ .string = tc.type }, StringContext{});
            try tc_obj.putContext(allocator, "function", json.Value{ .object = func_obj }, StringContext{});
            try arr.append(json.Value{ .object = tc_obj });
        }
        try obj.putContext(allocator, "tool_calls", json.Value{ .array = arr }, StringContext{});
    }

    if (msg.tool_call_id) |id| {
        try obj.putContext(allocator, "tool_call_id", json.Value{ .string = id }, StringContext{});
    }

    if (msg.name) |n| {
        try obj.putContext(allocator, "name", json.Value{ .string = n }, StringContext{});
    }

    return json.Value{ .object = obj };
}

fn messageFromJson(value: json.Value, allocator: std.mem.Allocator) !Message {
    const obj = value.object;
    const role = try Role.fromString(obj.get("role").?.string);

    const content = if (obj.get("content")) |c| try allocator.dupe(u8, c.string) else null;

    var tool_calls: ?[]ToolCall = null;
    if (obj.get("tool_calls")) |tcs| {
        const arr = tcs.array;
        const calls = try allocator.alloc(ToolCall, arr.items.len);
        for (arr.items, 0..) |item, i| {
            const tc_o = item.object;
            const fn_o = tc_o.get("function").?.object;
            calls[i] = ToolCall{
                .id = try allocator.dupe(u8, tc_o.get("id").?.string),
                .type = try allocator.dupe(u8, tc_o.get("type").?.string),
                .function = .{
                    .name = try allocator.dupe(u8, fn_o.get("name").?.string),
                    .arguments = try allocator.dupe(u8, fn_o.get("arguments").?.string),
                },
            };
        }
        tool_calls = calls;
    }

    const tool_call_id = if (obj.get("tool_call_id")) |id| try allocator.dupe(u8, id.string) else null;
    const name = if (obj.get("name")) |n| try allocator.dupe(u8, n.string) else null;

    return Message{
        .role = role,
        .content = content,
        .tool_calls = tool_calls,
        .tool_call_id = tool_call_id,
        .name = name,
    };
}

pub fn saveHistory(allocator: std.mem.Allocator, path: []const u8, messages: []const Message) !void {
    var arr = std.array_list.Managed(json.Value).init(allocator);
    for (messages) |*msg| {
        try arr.append(try messageToJson(msg, allocator));
    }

    const root = json.Value{ .array = arr };
    const output = try std.fmt.allocPrint(allocator, "{f}", .{std.json.fmt(root, .{})});
    defer allocator.free(output);

    try io.writeFile(path, output);
}

pub fn loadHistory(allocator: std.mem.Allocator, path: []const u8) ![]Message {
    const content = try io.readFile(path, allocator);
    defer allocator.free(content);

    const root = try json.parseFromSlice(json.Value, allocator, content, .{});
    defer root.deinit();

    const arr = root.value.array;
    var messages = std.array_list.Managed(Message).init(allocator);
    for (arr.items) |item| {
        try messages.append(try messageFromJson(item, allocator));
    }
    return messages.toOwnedSlice();
}
