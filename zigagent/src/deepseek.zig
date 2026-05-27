const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const http = @import("http.zig");

const Message = types.Message;
const ToolDefinition = types.ToolDefinition;
const Config = types.Config;
const ToolCall = types.ToolCall;

pub const DeepSeekProvider = struct {
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) DeepSeekProvider {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DeepSeekProvider) void {
        _ = self;
    }

    pub fn chat(
        _: *DeepSeekProvider,
        allocator: std.mem.Allocator,
        messages: []const Message,
        tools: []const ToolDefinition,
        config: *const Config,
        on_token: *const fn (token: []const u8) void,
        on_tool_call: *const fn (call: types.ToolCall) void,
    ) !Message {
        const api_key = config.deepseek_api_key orelse {
            std.debug.print("Error: DeepSeek API key not set. Set DEEPSEEK_API_KEY env var or in config.\n", .{});
            return Message{ .role = .assistant, .content = try allocator.dupe(u8, "Error: API key not configured") };
        };

        const url = try std.fmt.allocPrint(allocator, "{s}/v1/chat/completions", .{config.deepseek_base_url});
        defer allocator.free(url);

        const body = try buildRequestBody(allocator, messages, tools, config);
        defer allocator.free(body);

        const headers = [_][2][]const u8{
            .{ "Content-Type", "application/json" },
            .{ "Authorization", try std.fmt.allocPrint(allocator, "Bearer {s}", .{api_key}) },
            .{ "Accept", "text/event-stream" },
        };
        defer {
            allocator.free(headers[1][1]);
        }

        const response = try http.postStreaming(
            allocator,
            url,
            &headers,
            body,
            config.request_timeout_ms,
            on_token,
        );

        if (!response.ok) {
            const error_msg = try std.fmt.allocPrint(allocator, "DeepSeek API error (status {d}): {s}", .{ response.status, response.body });
            std.debug.print("{s}\n", .{error_msg});
            allocator.free(error_msg);
            allocator.free(response.body);
            return Message{ .role = .assistant, .content = try allocator.dupe(u8, "Error: API request failed") };
        }

        const result = try processStreamedResponse(allocator, response.body, on_token, on_tool_call);
        allocator.free(response.body);
        return result;
    }

    fn appendFormat(list: *std.array_list.Managed(u8), allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
        const s = try std.fmt.allocPrint(allocator, fmt, args);
        defer allocator.free(s);
        try list.appendSlice(s);
    }

    fn buildRequestBody(
        allocator: std.mem.Allocator,
        messages: []const Message,
        tools: []const ToolDefinition,
        config: *const Config,
    ) ![]const u8 {
        var buf = std.array_list.Managed(u8).init(allocator);

        try buf.appendSlice("{");
        try appendFormat(&buf, allocator, "\"model\": \"{s}\",", .{config.model});
        try appendFormat(&buf, allocator, "\"max_tokens\": {d},", .{config.max_tokens});
        try appendFormat(&buf, allocator, "\"temperature\": {d},", .{config.temperature});
        try appendFormat(&buf, allocator, "\"top_p\": {d},", .{config.top_p});
        try buf.appendSlice("\"stream\": true,");
        try buf.appendSlice("\"stream_options\": {\"include_usage\": true},");

        try buf.appendSlice("\"messages\": [");
        for (messages, 0..) |msg, i| {
            if (i > 0) try buf.appendSlice(",");
            try buf.appendSlice("{");
            try appendFormat(&buf, allocator, "\"role\": \"{s}\"", .{msg.role.toString()});

            if (msg.content) |c| {
                try buf.appendSlice(",");
                try appendFormat(&buf, allocator, "\"content\": {f}", .{std.json.fmt(std.json.Value{ .string = c }, .{})});
            }

            if (msg.tool_calls) |tc| {
                try buf.appendSlice(",\"tool_calls\":[");
                for (tc, 0..) |call, j| {
                    if (j > 0) try buf.appendSlice(",");
                    try buf.appendSlice("{");
                    try appendFormat(&buf, allocator, "\"id\":\"{s}\",\"type\":\"{s}\",\"function\":{{\"name\":\"{s}\",\"arguments\":{s}}}", .{ call.id, call.type, call.function.name, call.function.arguments });
                    try buf.appendSlice("}");
                }
                try buf.appendSlice("]");
            }

            if (msg.tool_call_id) |id| {
                try appendFormat(&buf, allocator, ",\"tool_call_id\":\"{s}\"", .{id});
            }
            if (msg.name) |n| {
                try appendFormat(&buf, allocator, ",\"name\":\"{s}\"", .{n});
            }

            try buf.appendSlice("}");
        }
        try buf.appendSlice("]");

        if (tools.len > 0) {
            try buf.appendSlice(",\"tools\":[");
            for (tools, 0..) |tool, i| {
                if (i > 0) try buf.appendSlice(",");
                const tool_json = try tool.toJSON(allocator);
                try buf.appendSlice(try std.fmt.allocPrint(allocator, "{f}", .{std.json.fmt(tool_json, .{})}));
            }
            try buf.appendSlice("]");
        }

        try buf.appendSlice("}");

        return try buf.toOwnedSlice();
    }

    fn processStreamedResponse(
        allocator: std.mem.Allocator,
        response_body: []const u8,
        on_token: *const fn (token: []const u8) void,
        on_tool_call: *const fn (call: types.ToolCall) void,
    ) !Message {
        var content_buf = std.array_list.Managed(u8).init(allocator);
        errdefer content_buf.deinit();

        var tool_call_builders = std.AutoHashMap(usize, ToolCallBuilder).init(allocator);
        defer tool_call_builders.deinit();

        var lines = std.mem.splitScalar(u8, response_body, '\n');
        while (lines.next()) |line| {
            const trimmed = std.mem.trim(u8, line, &[_]u8{ ' ', '\t', '\n', '\r' });
            if (trimmed.len == 0) continue;
            if (!std.mem.startsWith(u8, trimmed, "data: ")) continue;

            const data = trimmed["data: ".len..];
            if (std.mem.eql(u8, data, "[DONE]")) break;

            const parsed = json.parseFromSlice(json.Value, allocator, data, .{}) catch continue;
            defer parsed.deinit();

            const obj = parsed.value.object;
            const choices = obj.get("choices") orelse continue;
            if (choices.array.items.len == 0) continue;
            const choice = choices.array.items[0].object;
            const delta = choice.get("delta") orelse continue;
            const delta_obj = delta.object;

            if (delta_obj.get("content")) |c| {
                if (c == .string and c.string.len > 0) {
                    content_buf.appendSlice(c.string) catch {};
                    on_token(c.string);
                }
            }

            if (delta_obj.get("reasoning_content")) |rc| {
                if (rc == .string and rc.string.len > 0) {
                    on_token(rc.string);
                }
            }

            if (delta_obj.get("tool_calls")) |tc| {
                for (tc.array.items) |call_chunk| {
                    const cc = call_chunk.object;
                    const index = @as(usize, @intCast(cc.get("index").?.integer));

                    var builder = if (tool_call_builders.getPtr(index)) |b| b else blk: {
                        try tool_call_builders.put(index, ToolCallBuilder{});
                        break :blk tool_call_builders.getPtr(index).?;
                    };

                    if (cc.get("id")) |id_val| {
                        builder.id = try allocator.dupe(u8, id_val.string);
                    }
                    if (cc.get("type")) |t| {
                        builder.type = try allocator.dupe(u8, t.string);
                    }
                    if (cc.get("function")) |f| {
                        const f_obj = f.object;
                        if (f_obj.get("name")) |n| {
                            if (builder.function_name) |old| allocator.free(old);
                            builder.function_name = try allocator.dupe(u8, n.string);
                        }
                        if (f_obj.get("arguments")) |a| {
                            if (builder.function_arguments) |old| allocator.free(old);
                            const new_args = if (builder.function_arguments) |existing| blk: {
                                const combined = try std.fmt.allocPrint(allocator, "{s}{s}", .{ existing, a.string });
                                allocator.free(existing);
                                break :blk combined;
                            } else try allocator.dupe(u8, a.string);
                            builder.function_arguments = new_args;
                        }
                    }
                }
            }
        }

        var tool_calls: ?[]ToolCall = null;
        if (tool_call_builders.count() > 0) {
            var calls = std.array_list.Managed(ToolCall).init(allocator);
            var iter = tool_call_builders.iterator();
            while (iter.next()) |entry| {
                const b = entry.value_ptr;
                const call = ToolCall{
                    .id = if (b.id) |id| try allocator.dupe(u8, id) else try allocator.dupe(u8, "unknown"),
                    .type = if (b.type) |t| try allocator.dupe(u8, t) else try allocator.dupe(u8, "function"),
                    .function = .{
                        .name = if (b.function_name) |n| try allocator.dupe(u8, n) else try allocator.dupe(u8, "unknown"),
                        .arguments = if (b.function_arguments) |a| try allocator.dupe(u8, a) else try allocator.dupe(u8, "{}"),
                    },
                };
                on_tool_call(call);
                calls.append(call) catch {};
            }
            tool_calls = try calls.toOwnedSlice();
        }

        return Message{
            .role = .assistant,
            .content = if (content_buf.items.len > 0) try content_buf.toOwnedSlice() else null,
            .tool_calls = tool_calls,
        };
    }
};

const ToolCallBuilder = struct {
    id: ?[]const u8 = null,
    type: ?[]const u8 = null,
    function_name: ?[]const u8 = null,
    function_arguments: ?[]const u8 = null,
};
