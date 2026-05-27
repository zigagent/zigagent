const std = @import("std");
const types = @import("types.zig");
const config_mod = @import("config.zig");
const cli_mod = @import("cli.zig");
const agent_mod = @import("agent.zig");
const history = @import("history.zig");

const Config = types.Config;
const Agent = agent_mod.Agent;

pub fn main(init: std.process.Init.Minimal) !void {
    const allocator = std.heap.page_allocator;

    const args = cli_mod.parseArgs(allocator, init.args) catch |err| {
        std.debug.print("Error parsing arguments: {}\n\n", .{err});
        cli_mod.printHelp();
        return;
    };

    if (args.help) {
        cli_mod.printHelp();
        return;
    }

    if (args.version) {
        cli_mod.printVersion();
        return;
    }

    if (args.task == null and !args.interactive) {
        cli_mod.printHelp();
        return;
    }

    var config: Config = config_mod.loadConfig(allocator, args.config_path) catch blk: {
        std.debug.print("Warning: Using default config\n", .{});
        break :blk Config{};
    };

    if (args.provider) |p| {
        config.provider = p;
    }
    if (args.model) |m| {
        config.model = m;
    }
    if (args.verbose) {
        config.verbose = true;
    }
    if (args.skill_dirs) |sd| {
        config.skills_dir = sd;
    }
    if (args.agent_name) |an| {
        config.agent_name = an;
    }

    if (config.provider == .openrouter and std.mem.eql(u8, config.model, "deepseek-chat")) {
        config.model = config.openrouter_model;
    }

    if (config.verbose) {
        std.debug.print("Config: provider={s}, model={s}\n", .{ config.provider.toString(), config.model });
        std.debug.print("  skills_dir: {s}\n", .{config.skills_dir});
        std.debug.print("  max_tokens: {d}, temperature: {d}\n", .{ config.max_tokens, config.temperature });
    }

    var agent = try Agent.init(allocator, config);
    defer agent.deinit();

    try agent.setupBuiltinTools();
    try agent.setupSkillTools();

    try agent.loadSkills(config.skills_dir);

    if (args.resume_conversation) {
        if (history.loadHistory(allocator, config.history_file)) |loaded| {
            for (loaded) |*msg| {
                if (msg.role == .system) {
                    msg.deinit(allocator);
                    continue;
                }
                try agent.messages.append(msg.*);
            }
            allocator.free(loaded);
        } else |err| {
            std.debug.print("Warning: Could not load history '{s}': {}\n", .{ config.history_file, err });
        }
    }

    if (args.interactive) {
        try runInteractive(&agent, config.history_file);
    } else if (args.task) |task| {
        try runTask(&agent, task, config.history_file);
    }
}

fn runTask(agent: *Agent, task: []const u8, history_file: []const u8) !void {
    if (agent.verbose) {
        std.debug.print("\nTask: {s}\n", .{task});
        std.debug.print("───\n", .{});
    }

    agent.run(task) catch |err| {
        std.debug.print("\nError during execution: {}\n", .{err});
    };

    history.saveHistory(agent.allocator, history_file, agent.messages.items) catch |err| {
        std.debug.print("Warning: Could not save history: {}\n", .{err});
    };

    std.debug.print("\n\n───\n", .{});
}

fn runInteractive(agent: *Agent, history_file: []const u8) !void {
    const c = @cImport({
        @cInclude("stdio.h");
        @cInclude("string.h");
    });

    std.debug.print(
        \\╔══════════════════════════════════════╗
        \\║        ZigAgent v0.1.0              ║
        \\║  Advanced CLI Agent System           ║
        \\╚══════════════════════════════════════╝
        \\
        \\Type 'exit' or 'quit' to exit.
        \\Type '/help' for commands.
        \\
        \\
    , .{});

    var buf = std.array_list.Managed(u8).init(agent.allocator);
    defer buf.deinit();

    while (true) {
        _ = c.printf("╰─ ");
        _ = c.fflush(c.stdout());

        buf.clearRetainingCapacity();

        var ch: [1]u8 = undefined;
        while (true) {
            const n = c.fread(&ch, 1, 1, c.stdin());
            if (n == 0) {
                std.debug.print("\n", .{});
                return;
            }
            if (ch[0] == '\n') break;
            try buf.append(ch[0]);
        }

        const line = std.mem.trim(u8, buf.items, &[_]u8{ ' ', '\t', '\n', '\r' });
        if (line.len == 0) continue;

        if (std.mem.eql(u8, line, "exit") or std.mem.eql(u8, line, "quit")) {
            std.debug.print("Goodbye!\n", .{});
            break;
        }

        if (std.mem.eql(u8, line, "/help")) {
            std.debug.print(
                \\Commands:
                \\  /help       Show this help
                \\  /clear      Clear conversation history
                \\  /history    Show conversation history
                \\  /tools      List available tools
                \\  /skills     List loaded skills
                \\  /config     Show current config
                \\  /retry      Retry last message
                \\  exit/quit   Exit
                \\
            , .{});
            continue;
        }

        if (std.mem.eql(u8, line, "/clear")) {
            agent.messages.clearRetainingCapacity();
            std.debug.print("Conversation history cleared.\n", .{});
            continue;
        }

        if (std.mem.eql(u8, line, "/history")) {
            try agent.printMessages();
            continue;
        }

        if (std.mem.eql(u8, line, "/tools")) {
            std.debug.print("Available tools:\n", .{});
            for (agent.tools.items) |tool| {
                std.debug.print("  - {s}: {s}\n", .{ tool.name, tool.description });
            }
            continue;
        }

        if (std.mem.eql(u8, line, "/skills")) {
            std.debug.print("Loaded skills:\n", .{});
            if (agent.skills.len == 0) {
                std.debug.print("  (none)\n", .{});
            }
            for (agent.skills) |skill| {
                std.debug.print("  - {s} v{s}: {s} ({d} tools)\n", .{ skill.name, skill.version, skill.description, skill.tools.len });
            }
            continue;
        }

        if (std.mem.eql(u8, line, "/config")) {
            std.debug.print(
                \\Provider: {s}
                \\Model: {s}
                \\Skills dir: {s}
                \\Max tokens: {d}
                \\Temperature: {d}
                \\Top P: {d}
                \\Verbose: {}
                \\
            , .{ agent.config.provider.toString(), agent.config.model, agent.config.skills_dir, agent.config.max_tokens, agent.config.temperature, agent.config.top_p, agent.config.verbose });
            continue;
        }

        if (std.mem.eql(u8, line, "/retry")) {
            if (agent.messages.items.len > 0) {
                var last_msg = agent.messages.pop().?;
                last_msg.deinit(agent.allocator);
            }
            std.debug.print("Retrying...\n", .{});
            continue;
        }

        agent.run(line) catch |err| {
            std.debug.print("\nError: {}\n", .{err});
        };

        history.saveHistory(agent.allocator, history_file, agent.messages.items) catch |err| {
            std.debug.print("Warning: Could not save history: {}\n", .{err});
        };

        std.debug.print("\n", .{});
    }
}
