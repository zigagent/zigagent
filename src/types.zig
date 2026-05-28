const std = @import("std");
const json = std.json;

pub const Role = enum {
    system,
    user,
    assistant,
    tool,

    pub fn fromString(s: []const u8) !Role {
        if (std.mem.eql(u8, s, "system")) return .system;
        if (std.mem.eql(u8, s, "user")) return .user;
        if (std.mem.eql(u8, s, "assistant")) return .assistant;
        if (std.mem.eql(u8, s, "tool")) return .tool;
        return error.UnknownRole;
    }

    pub fn toString(self: Role) []const u8 {
        return switch (self) {
            .system => "system",
            .user => "user",
            .assistant => "assistant",
            .tool => "tool",
        };
    }
};

pub const ToolCall = struct {
    id: []const u8,
    type: []const u8 = "function",
    function: ToolCallFunction,
};

pub const ToolCallFunction = struct {
    name: []const u8,
    arguments: []const u8,
};

pub const Message = struct {
    role: Role,
    content: ?[]const u8 = null,
    tool_calls: ?[]ToolCall = null,
    tool_call_id: ?[]const u8 = null,
    name: ?[]const u8 = null,

    pub fn deinit(self: *Message, allocator: std.mem.Allocator) void {
        if (self.content) |c| allocator.free(c);
        if (self.tool_calls) |tc| {
            for (tc) |call| {
                allocator.free(call.id);
                allocator.free(call.function.name);
                allocator.free(call.function.arguments);
            }
            allocator.free(tc);
        }
        if (self.tool_call_id) |id| allocator.free(id);
        if (self.name) |n| allocator.free(n);
    }

    pub fn clone(self: *const Message, allocator: std.mem.Allocator) !Message {
        return Message{
            .role = self.role,
            .content = if (self.content) |c| try allocator.dupe(u8, c) else null,
            .tool_calls = if (self.tool_calls) |tc| blk: {
                const calls = try allocator.alloc(ToolCall, tc.len);
                for (tc, 0..) |call, i| {
                    calls[i] = ToolCall{
                        .id = try allocator.dupe(u8, call.id),
                        .type = try allocator.dupe(u8, call.type),
                        .function = .{
                            .name = try allocator.dupe(u8, call.function.name),
                            .arguments = try allocator.dupe(u8, call.function.arguments),
                        },
                    };
                }
                break :blk calls;
            } else null,
            .tool_call_id = if (self.tool_call_id) |id| try allocator.dupe(u8, id) else null,
            .name = if (self.name) |n| try allocator.dupe(u8, n) else null,
        };
    }
};

pub const ToolParameter = struct {
    name: []const u8,
    type: []const u8,
    description: []const u8,
    required: bool = false,
    enum_values: ?[]const []const u8 = null,
};

pub const ToolDefinition = struct {
    name: []const u8,
    description: []const u8,
    parameters: []const ToolParameter,
    handler: *const fn (ctx: *anyopaque, args: json.Value, allocator: std.mem.Allocator) anyerror![]const u8,

    pub fn toJSON(self: *const ToolDefinition, allocator: std.mem.Allocator) !json.Value {
        var params: json.ObjectMap = .{};
        const StringContext = std.array_hash_map.StringContext;
        try params.putContext(allocator, "type", json.Value{ .string = "object" }, StringContext{});

        var properties: json.ObjectMap = .{};
        for (self.parameters) |param| {
            var prop: json.ObjectMap = .{};
            try prop.putContext(allocator, "type", json.Value{ .string = param.type }, StringContext{});
            try prop.putContext(allocator, "description", json.Value{ .string = param.description }, StringContext{});
            if (param.enum_values) |ev| {
                var enum_arr = std.array_list.Managed(json.Value).init(allocator);
                for (ev) |v| {
                    try enum_arr.append(json.Value{ .string = v });
                }
                try prop.putContext(allocator, "enum", json.Value{ .array = enum_arr }, StringContext{});
            }
            try properties.putContext(allocator, param.name, json.Value{ .object = prop }, StringContext{});
        }
        try params.putContext(allocator, "properties", json.Value{ .object = properties }, StringContext{});

        var required_arr = std.array_list.Managed(json.Value).init(allocator);
        for (self.parameters) |param| {
            if (param.required) {
                try required_arr.append(json.Value{ .string = param.name });
            }
        }
        try params.putContext(allocator, "required", json.Value{ .array = required_arr }, StringContext{});

        var obj: json.ObjectMap = .{};
        try obj.putContext(allocator, "type", json.Value{ .string = "function" }, StringContext{});
        try obj.putContext(allocator, "function", json.Value{ .object = obj2: {
            var func_obj: json.ObjectMap = .{};
            try func_obj.putContext(allocator, "name", json.Value{ .string = self.name }, StringContext{});
            try func_obj.putContext(allocator, "description", json.Value{ .string = self.description }, StringContext{});
            try func_obj.putContext(allocator, "parameters", json.Value{ .object = params }, StringContext{});
            break :obj2 func_obj;
        } }, StringContext{});
        return json.Value{ .object = obj };
    }
};

pub const ProviderType = enum {
    deepseek,
    openrouter,

    pub fn fromString(s: []const u8) !ProviderType {
        if (std.mem.eql(u8, s, "deepseek")) return .deepseek;
        if (std.mem.eql(u8, s, "openrouter")) return .openrouter;
        return error.UnknownProvider;
    }

    pub fn toString(self: ProviderType) []const u8 {
        return switch (self) {
            .deepseek => "deepseek",
            .openrouter => "openrouter",
        };
    }
};

pub const SkillDefinition = struct {
    name: []const u8,
    description: []const u8,
    version: []const u8 = "1.0.0",
    tools: []const ToolDefinition,
    system_prompt: ?[]const u8 = null,
};

pub const Config = struct {
    provider: ProviderType = .deepseek,
    model: []const u8 = "deepseek-chat",
    deepseek_api_key: ?[]const u8 = null,
    deepseek_base_url: []const u8 = "https://api.deepseek.com",
    openrouter_api_key: ?[]const u8 = null,
    openrouter_base_url: []const u8 = "https://openrouter.ai/api",
    openrouter_model: []const u8 = "deepseek/deepseek-chat",
    max_tokens: u32 = 4096,
    temperature: f64 = 0.7,
    top_p: f64 = 0.95,
    skills_dir: []const u8 = "./skills",
    agents_dir: []const u8 = "./agents",
    agent_name: ?[]const u8 = null,
    history_file: []const u8 = "./.zigagent_history.json",
    system_prompt: ?[]const u8 = null,
    verbose: bool = false,
    max_tool_rounds: u32 = 25,
    request_timeout_ms: u32 = 60000,
    thinking_tag: bool = true,
};

pub const CliArgs = struct {
    task: ?[]const u8 = null,
    interactive: bool = false,
    provider: ?ProviderType = null,
    model: ?[]const u8 = null,
    config_path: ?[]const u8 = null,
    verbose: bool = false,
    skill_dirs: ?[]const u8 = null,
    agent_name: ?[]const u8 = null,
    resume_conversation: bool = false,
    version: bool = false,
    help: bool = false,
};

pub const AgentDefinition = struct {
    name: []const u8,
    description: []const u8,
    version: []const u8 = "1.0.0",
    system_prompt: ?[]const u8 = null,
    model: ?[]const u8 = null,
    skills: []const []const u8,
    tools: []const []const u8,
    temperature: ?f64 = null,
    max_tokens: ?u32 = null,
    thinking_tag: ?bool = null,
};
