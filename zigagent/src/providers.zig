const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const http = @import("http.zig");

const Message = types.Message;
const ToolDefinition = types.ToolDefinition;
const Config = types.Config;
const Role = types.Role;

pub const Provider = union(enum) {
    deepseek: *DeepSeekProvider,
    openrouter: *OpenRouterProvider,

    pub fn chat(
        self: *Provider,
        allocator: std.mem.Allocator,
        messages: []const Message,
        tools: []const ToolDefinition,
        config: *const Config,
        on_token: *const fn (token: []const u8) void,
        on_tool_call: *const fn (call: types.ToolCall) void,
    ) !Message {
        return switch (self.*) {
            .deepseek => |p| p.chat(allocator, messages, tools, config, on_token, on_tool_call),
            .openrouter => |p| p.chat(allocator, messages, tools, config, on_token, on_tool_call),
        };
    }

    pub fn deinit(self: *Provider, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .deepseek => |p| {
                p.deinit();
                allocator.destroy(p);
            },
            .openrouter => |p| {
                p.deinit();
                allocator.destroy(p);
            },
        }
    }
};

const ParseResult = struct {
    content: ?[]const u8 = null,
    tool_calls: ?[]types.ToolCall = null,
    usage: ?Usage = null,
};

const Usage = struct {
    prompt_tokens: u32 = 0,
    completion_tokens: u32 = 0,
    total_tokens: u32 = 0,
};

fn parseChatResponse(allocator: std.mem.Allocator, response_body: []const u8) !ParseResult {
    const root = try json.parseFromSlice(json.Value, allocator, response_body, .{});
    defer root.deinit();

    const obj = root.value.object;
    const choices = obj.get("choices").?.array;
    if (choices.len == 0) return ParseResult{};

    const choice = choices[0].object;
    const delta = choice.get("delta") orelse choice.get("message") orelse return ParseResult{};
    const delta_obj = delta.object;

    var result = ParseResult{};

    if (delta_obj.get("content")) |c| {
        if (c == .string and c.string.len > 0) {
            result.content = try allocator.dupe(u8, c.string);
        }
    }

    if (delta_obj.get("tool_calls")) |tc| {
        const calls_arr = tc.array;
        var calls = std.array_list.Managed(types.ToolCall).init(allocator);

        for (calls_arr) |call_val| {
            const call_obj = call_val.object;
            const id = call_obj.get("id").?.string;
            const func_obj = call_obj.get("function").?.object;
            const name = func_obj.get("name").?.string;
            const args = func_obj.get("arguments").?.string;

            calls.append(.{
                .id = try allocator.dupe(u8, id),
                .type = "function",
                .function = .{
                    .name = try allocator.dupe(u8, name),
                    .arguments = try allocator.dupe(u8, args),
                },
            }) catch {};
        }
        result.tool_calls = try calls.toOwnedSlice();
    }

    if (obj.get("usage")) |u| {
        const u_obj = u.object;
        result.usage = Usage{
            .prompt_tokens = @intCast(u_obj.get("prompt_tokens").?.integer),
            .completion_tokens = @intCast(u_obj.get("completion_tokens").?.integer),
            .total_tokens = @intCast(u_obj.get("total_tokens").?.integer),
        };
    }

    return result;
}

fn appendFormat(list: *std.array_list.Managed(u8), allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
    const s = try std.fmt.allocPrint(allocator, fmt, args);
    defer allocator.free(s);
    try list.appendSlice(s);
}

fn buildChatBody(
    allocator: std.mem.Allocator,
    messages: []const Message,
    tools: []const ToolDefinition,
    config: *const Config,
    stream: bool,
) ![]const u8 {
    var body = std.array_list.Managed(u8).init(allocator);

    try body.appendSlice("{\n");
    try appendFormat(&body, allocator, "\"model\": \"{s}\",\n", .{config.model});
    try appendFormat(&body, allocator, "\"max_tokens\": {d},\n", .{config.max_tokens});
    try appendFormat(&body, allocator, "\"temperature\": {d},\n", .{config.temperature});
    try appendFormat(&body, allocator, "\"top_p\": {d},\n", .{config.top_p});
    try appendFormat(&body, allocator, "\"stream\": {s},\n", .{if (stream) "true" else "false"});

    try body.appendSlice("\"messages\": [\n");
    for (messages, 0..) |msg, i| {
        if (i > 0) try body.appendSlice(",\n");
        try body.appendSlice("{\n");
        try appendFormat(&body, allocator, "\"role\": \"{s}\"", .{msg.role.toString()});

        if (msg.content) |c| {
            try appendFormat(&body, allocator, ",\n\"content\": {f}", .{std.json.fmt(std.json.Value{ .string = c }, .{})});
        }

        if (msg.tool_calls) |tc| {
            try body.appendSlice(",\n\"tool_calls\": [\n");
            for (tc, 0..) |call, j| {
                if (j > 0) try body.appendSlice(",\n");
                try body.appendSlice("{\n");
                try appendFormat(&body, allocator, "\"id\": \"{s}\",\n", .{call.id});
                try appendFormat(&body, allocator, "\"type\": \"{s}\",\n", .{call.type});
                try body.appendSlice("\"function\": {\n");
                try appendFormat(&body, allocator, "\"name\": \"{s}\",\n", .{call.function.name});
                try appendFormat(&body, allocator, "\"arguments\": {s}\n", .{call.function.arguments});
                try body.appendSlice("}\n");
                try body.appendSlice("}");
            }
            try body.appendSlice("]\n");
        }

        if (msg.tool_call_id) |id| {
            try appendFormat(&body, allocator, ",\n\"tool_call_id\": \"{s}\"", .{id});
        }

        if (msg.name) |n| {
            try appendFormat(&body, allocator, ",\n\"name\": \"{s}\"", .{n});
        }

        try body.appendSlice("}");
    }

    try body.appendSlice("\n]");

    if (tools.len > 0) {
        try body.appendSlice(",\n\"tools\": [\n");
        for (tools, 0..) |tool, i| {
            if (i > 0) try body.appendSlice(",\n");
            const tool_json = try tool.toJSON(allocator);
            try body.appendSlice(try std.fmt.allocPrint(allocator, "{f}", .{std.json.fmt(tool_json, .{})}));
        }
        try body.appendSlice("\n]");
    }

    try body.appendSlice("\n}");

    return try body.toOwnedSlice();
}

fn buildStreamBody(
    allocator: std.mem.Allocator,
    messages: []const Message,
    tools: []const ToolDefinition,
    config: *const Config,
) ![]const u8 {
    return buildChatBody(allocator, messages, tools, config, true);
}

fn processStreamedResponse(
    allocator: std.mem.Allocator,
    response_body: []const u8,
    on_token: *const fn (token: []const u8) void,
    on_tool_call: *const fn (call: types.ToolCall) void,
) !Message {
    _ = on_tool_call;
    var content_buf = std.array_list.Managed(u8).init(allocator);
    var tool_calls_map = std.array_hash_map.String(std.array_list.Managed(u8)){};

    var lines = std.mem.splitScalar(u8, response_body, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line);
        if (trimmed.len == 0) continue;
        if (!std.mem.startsWith(u8, trimmed, "data: ")) continue;

        const data = trimmed["data: ".len..];
        if (std.mem.eql(u8, data, "[DONE]")) break;

        const parsed = json.parseFromSlice(json.Value, allocator, data, .{}) catch continue;
        defer parsed.deinit();

        const obj = parsed.value.object;
        const choices = obj.get("choices") orelse continue;
        if (choices.array.len == 0) continue;
        const choice = choices.array[0].object;
        const delta = choice.get("delta") orelse continue;
        const delta_obj = delta.object;

        if (delta_obj.get("content")) |c| {
            if (c == .string) {
                content_buf.appendSlice(c.string) catch {};
                on_token(c.string);
            }
        }

        if (delta_obj.get("tool_calls")) |tc| {
            for (tc.array) |call_chunk| {
                const cc = call_chunk.object;
                const index = if (cc.get("index")) |idx| @as(usize, @intCast(idx.integer)) else @as(usize, 0);
                const index_str = try std.fmt.allocPrint(allocator, "{d}", .{index});
                defer allocator.free(index_str);

                if (!tool_calls_map.contains(index_str)) {
                    tool_calls_map.put(allocator, index_str, std.array_list.Managed(u8).init(allocator)) catch {};
                }

                if (cc.get("id")) |id_val| {
                    tool_calls_map.getPtr(index_str).?.appendSlice(id_val.string) catch {};
                }
                if (cc.get("function")) |f| {
                    const f_obj = f.object;
                    if (f_obj.get("name")) |n| {
                        tool_calls_map.getPtr(index_str).?.appendSlice("___NAME___") catch {};
                        tool_calls_map.getPtr(index_str).?.appendSlice(n.string) catch {};
                    }
                    if (f_obj.get("arguments")) |a| {
                        tool_calls_map.getPtr(index_str).?.appendSlice("___ARGS___") catch {};
                        tool_calls_map.getPtr(index_str).?.appendSlice(a.string) catch {};
                    }
                }
            }
        }
    }

    var tool_calls: ?[]types.ToolCall = null;
    if (tool_calls_map.count() > 0) {
        var calls = std.array_list.Managed(types.ToolCall).init(allocator);
        var iter = tool_calls_map.iterator();
        while (iter.next()) |entry| {
            const raw = entry.value_ptr.items;
            const raw_str = raw;

            var name: []const u8 = "unknown";
            var args: []const u8 = "{}";
            var id: []const u8 = "call_unknown";

            var parts = std.mem.splitSequence(u8, raw_str, "___NAME___");
            if (parts.next()) |before_name| {
                id = before_name;
                if (parts.next()) |after_name| {
                    var name_parts = std.mem.splitSequence(u8, after_name, "___ARGS___");
                    name = name_parts.next() orelse "unknown";
                    args = name_parts.next() orelse "{}";
                }
            }

            calls.append(.{
                .id = try allocator.dupe(u8, id),
                .type = "function",
                .function = .{
                    .name = try allocator.dupe(u8, name),
                    .arguments = try allocator.dupe(u8, args),
                },
            }) catch {};
        }
        tool_calls = try calls.toOwnedSlice();
    }

    return Message{
        .role = .assistant,
        .content = if (content_buf.items.len > 0) try content_buf.toOwnedSlice() else null,
        .tool_calls = tool_calls,
    };
}

fn processNonStreamedResponse(
    allocator: std.mem.Allocator,
    response_body: []const u8,
) !Message {
    const root = try json.parseFromSlice(json.Value, allocator, response_body, .{});
    defer root.deinit();

    const obj = root.value.object;
    if (obj.get("error")) |err_val| {
        const err_obj = err_val.object;
        std.debug.print("API Error: {s}\n", .{err_obj.get("message").?.string});
        return Message{ .role = .assistant, .content = try allocator.dupe(u8, "Error: API returned an error") };
    }

    const choices = obj.get("choices").?.array;
    if (choices.len == 0) return Message{ .role = .assistant, .content = try allocator.dupe(u8, "") };

    const choice = choices[0].object;
    const msg = choice.get("message").?.object;

    var content: ?[]const u8 = null;
    if (msg.get("content")) |c| {
        if (c == .string) {
            content = try allocator.dupe(u8, c.string);
        }
    }

    var tool_calls: ?[]types.ToolCall = null;
    if (msg.get("tool_calls")) |tc| {
        var calls = std.array_list.Managed(types.ToolCall).init(allocator);
        for (tc.array) |call_val| {
            const call_obj = call_val.object;
            const func_obj = call_obj.get("function").?.object;
            calls.append(.{
                .id = try allocator.dupe(u8, call_obj.get("id").?.string),
                .type = try allocator.dupe(u8, call_obj.get("type").?.string),
                .function = .{
                    .name = try allocator.dupe(u8, func_obj.get("name").?.string),
                    .arguments = try allocator.dupe(u8, func_obj.get("arguments").?.string),
                },
            }) catch {};
        }
        tool_calls = try calls.toOwnedSlice();
    }

    return Message{ .role = .assistant, .content = content, .tool_calls = tool_calls };
}

const DeepSeekProvider = @import("deepseek.zig").DeepSeekProvider;
const OpenRouterProvider = @import("openrouter.zig").OpenRouterProvider;
