const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const config_mod = @import("config.zig");
const tools_mod = @import("tools.zig");
const skill_mod = @import("skill.zig");
const deepseek = @import("deepseek.zig");
const openrouter = @import("openrouter.zig");

const Message = types.Message;
const ToolDefinition = types.ToolDefinition;
const ToolCall = types.ToolCall;
const Config = types.Config;
const Role = types.Role;
const SkillDefinition = types.SkillDefinition;

const ToolContext = tools_mod.ToolContext;

pub const Agent = struct {
    allocator: std.mem.Allocator,
    config: Config,
    messages: std.array_list.Managed(Message),
    tools: std.array_list.Managed(ToolDefinition),
    skills: []SkillDefinition,
    tool_context: ToolContext,
    provider: Provider,
    verbose: bool,
    rounds: u32,
    max_rounds: u32,
    completed: bool,

    const Provider = union(enum) {
        deepseek: *deepseek.DeepSeekProvider,
        openrouter: *openrouter.OpenRouterProvider,

        fn deinit(self: *Provider, allocator: std.mem.Allocator) void {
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

    pub fn init(allocator: std.mem.Allocator, config: Config) !Agent {
        var provider: Provider = undefined;
        if (config.provider == .deepseek) {
            const p = try allocator.create(deepseek.DeepSeekProvider);
            p.* = deepseek.DeepSeekProvider.init(allocator);
            provider = .{ .deepseek = p };
        } else {
            const p = try allocator.create(openrouter.OpenRouterProvider);
            p.* = openrouter.OpenRouterProvider.init(allocator);
            provider = .{ .openrouter = p };
        }

        const tool_context = ToolContext{
            .allocator = allocator,
            .cwd = ".",
            .allow_fs_write = true,
            .allow_exec = true,
            .allow_net = true,
            .verbose = config.verbose,
        };

        return Agent{
            .allocator = allocator,
            .config = config,
            .messages = std.array_list.Managed(Message).init(allocator),
            .tools = std.array_list.Managed(ToolDefinition).init(allocator),
            .skills = &[_]SkillDefinition{},
            .tool_context = tool_context,
            .provider = provider,
            .verbose = config.verbose,
            .rounds = 0,
            .max_rounds = config.max_tool_rounds,
            .completed = false,
        };
    }

    pub fn deinit(self: *Agent) void {
        self.provider.deinit(self.allocator);
        for (self.messages.items) |*msg| {
            msg.deinit(self.allocator);
        }
        self.messages.deinit();
        self.tools.deinit();
    }

    pub fn loadSkills(self: *Agent, skills_dir: []const u8) !void {
        var loader = skill_mod.SkillLoader.init(self.allocator);
        self.skills = try loader.loadSkillsFromDir(skills_dir);

        if (self.verbose) {
            std.debug.print("Loaded {d} skills\n", .{self.skills.len});
            for (self.skills) |skill| {
                std.debug.print("  - {s}: {s} ({d} tools)\n", .{ skill.name, skill.description, skill.tools.len });
            }
        }
    }

    pub fn setupBuiltinTools(self: *Agent) !void {
        const builtin = try tools_mod.getBuiltinTools(self.allocator);
        for (builtin) |tool| {
            try self.tools.append(tool);
        }
    }

    pub fn setupSkillTools(self: *Agent) !void {
        for (self.skills) |skill| {
            for (skill.tools) |tool| {
                try self.tools.append(tool);
            }
        }
    }

    pub fn addSystemMessage(self: *Agent, content: []const u8) !void {
        try self.messages.append(Message{
            .role = .system,
            .content = try self.allocator.dupe(u8, content),
        });
    }

    pub fn addUserMessage(self: *Agent, content: []const u8) !void {
        try self.messages.append(Message{
            .role = .user,
            .content = try self.allocator.dupe(u8, content),
        });
    }

    pub fn addAssistantMessage(self: *Agent, content: ?[]const u8, tool_calls: ?[]ToolCall) !void {
        var msg = Message{
            .role = .assistant,
            .content = null,
            .tool_calls = null,
        };

        if (content) |c| {
            msg.content = try self.allocator.dupe(u8, c);
        }

        if (tool_calls) |tc| {
            msg.tool_calls = try self.allocator.alloc(ToolCall, tc.len);
            for (tc, 0..) |call, i| {
                msg.tool_calls.?[i] = ToolCall{
                    .id = try self.allocator.dupe(u8, call.id),
                    .type = try self.allocator.dupe(u8, call.type),
                    .function = .{
                        .name = try self.allocator.dupe(u8, call.function.name),
                        .arguments = try self.allocator.dupe(u8, call.function.arguments),
                    },
                };
            }
        }

        try self.messages.append(msg);
    }

    pub fn addToolResultMessage(self: *Agent, tool_call_id: []const u8, name: []const u8, result: []const u8) !void {
        try self.messages.append(Message{
            .role = .tool,
            .content = try self.allocator.dupe(u8, result),
            .tool_call_id = try self.allocator.dupe(u8, tool_call_id),
            .name = try self.allocator.dupe(u8, name),
        });
    }

    fn appendFormat(list: *std.array_list.Managed(u8), allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
        const s = try std.fmt.allocPrint(allocator, fmt, args);
        defer allocator.free(s);
        try list.appendSlice(s);
    }

    pub fn buildSystemPrompt(self: *Agent) ![]const u8 {
        var prompt = std.array_list.Managed(u8).init(self.allocator);

        try prompt.appendSlice(
            \\You are ZigAgent, an advanced AI agent with access to tools and skills.
            \\You can use tools to read/write files, execute commands, search code, and fetch web content.
            \\When you need to use a tool, include a tool_call in your response.
            \\Think step by step before taking actions.
            \\
        );

        if (self.skills.len > 0) {
            try prompt.appendSlice("\n\nAvailable skills:\n");
            for (self.skills) |skill| {
                try appendFormat(&prompt, self.allocator, "- {s}: {s}\n", .{ skill.name, skill.description });
                if (skill.system_prompt) |sp| {
                    try appendFormat(&prompt, self.allocator, "  System prompt: {s}\n", .{sp});
                }
            }
        }

        try prompt.appendSlice(
            \\\nAvailable tools: read_file, write_file, edit_file, list_files, grep_search, execute_command, web_fetch, launch_agent, think, finish
            \\
            \\IMPORTANT - Agent Launching:
            \\When the user asks to "launch", "spawn", or "invoke" an agent (e.g., "launch a researcher on topic X", "spawn an explorer to analyze Y"), use the launch_agent tool:
            \\- agent_type: "explorer" (fast code research), "task" (command execution), "researcher" (deep research), or "general" (complex work)
            \\- task_name: Short descriptive name
            \\- prompt: Detailed task description with full context (include everything the subagent needs to know)
            \\
            \\Use 'finish' tool when you have completed the task.
            \\
        );

        if (self.config.system_prompt) |sp| {
            try appendFormat(&prompt, self.allocator, "\n\nAdditional instructions:\n{s}\n", .{sp});
        }

        return try prompt.toOwnedSlice();
    }

    pub fn run(self: *Agent, task: []const u8) !void {
        const sys_prompt = try self.buildSystemPrompt();
        try self.addSystemMessage(sys_prompt);

        if (self.config.thinking_tag) {
            try self.addSystemMessage(
                "You should reason step by step. Put your reasoning inside  response tags before giving your answer."
            );
        }

        try self.addUserMessage(task);

        while (self.rounds < self.max_rounds and !self.completed) {
            self.rounds += 1;

            if (self.verbose) {
                std.debug.print("\n[{d}/{d}] Sending to LLM...\n", .{ self.rounds, self.max_rounds });
            }

            const response = try self.chatWithProvider();

            if (response.tool_calls) |calls| {
                try self.addAssistantMessage(response.content, calls);

                for (calls) |call| {
                    const result = try self.executeToolCall(call);
                    try self.addToolResultMessage(call.id, call.function.name, result);
                }
            } else {
                try self.addAssistantMessage(response.content, null);
                break;
            }
        }

        if (self.rounds >= self.max_rounds and !self.completed) {
            std.debug.print("\n⚠ Reached maximum tool call rounds ({d}).\n", .{self.max_rounds});
        }
    }

    fn chatWithProvider(self: *Agent) !Message {
        const on_token = struct {
            fn cb(token: []const u8) void {
                std.debug.print("{s}", .{token});
            }
        }.cb;

        const on_tool_call = struct {
            fn cb(call: ToolCall) void {
                std.debug.print("\n  → Tool call: {s}({s})\n", .{ call.function.name, call.function.arguments });
            }
        }.cb;

        std.debug.print("\n", .{});

        return switch (self.provider) {
            .deepseek => |p| p.chat(
                self.allocator,
                self.messages.items,
                self.tools.items,
                &self.config,
                &on_token,
                &on_tool_call,
            ),
            .openrouter => |p| p.chat(
                self.allocator,
                self.messages.items,
                self.tools.items,
                &self.config,
                &on_token,
                &on_tool_call,
            ),
        };
    }

    fn executeToolCall(self: *Agent, call: ToolCall) ![]const u8 {
        const parsed_args = try json.parseFromSlice(json.Value, self.allocator, call.function.arguments, .{});
        defer parsed_args.deinit();

        for (self.tools.items) |*tool| {
            if (std.mem.eql(u8, tool.name, call.function.name)) {
                if (std.mem.eql(u8, call.function.name, "finish")) {
                    self.completed = true;
                }

                if (self.verbose) {
                    std.debug.print("\n⚡ Executing tool: {s}\n", .{tool.name});
                }

                const result = try tool.handler(&self.tool_context, parsed_args.value, self.allocator);
                return result;
            }
        }

        return try std.fmt.allocPrint(self.allocator, "Error: Unknown tool '{s}'", .{call.function.name});
    }

    pub fn printMessages(self: *Agent) !void {
        for (self.messages.items) |msg| {
            std.debug.print("\n[{s}]", .{msg.role.toString()});
            if (msg.content) |c| {
                std.debug.print(" {s}", .{c});
            }
            if (msg.tool_calls) |tc| {
                for (tc) |call| {
                    std.debug.print("\n  🛠 {s}({s})", .{ call.function.name, call.function.arguments });
                }
            }
            std.debug.print("\n", .{});
        }
    }
};
