const std = @import("std");
const types = @import("types.zig");

const CliArgs = types.CliArgs;
const ProviderType = types.ProviderType;

pub fn parseArgs(allocator: std.mem.Allocator, args: std.process.Args) !CliArgs {
    var result = CliArgs{};

    var arg_iter = try args.iterateAllocator(allocator);
    defer arg_iter.deinit();

    _ = arg_iter.next();

    while (arg_iter.next()) |arg| {
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            result.help = true;
        } else if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-v")) {
            result.version = true;
        } else if (std.mem.eql(u8, arg, "--interactive") or std.mem.eql(u8, arg, "-i")) {
            result.interactive = true;
        } else if (std.mem.eql(u8, arg, "--verbose") or std.mem.eql(u8, arg, "-V")) {
            result.verbose = true;
        } else if (std.mem.eql(u8, arg, "--provider") or std.mem.eql(u8, arg, "-p")) {
            const val = arg_iter.next() orelse return error.MissingValue;
            result.provider = try ProviderType.fromString(val);
        } else if (std.mem.eql(u8, arg, "--model") or std.mem.eql(u8, arg, "-m")) {
            const val = arg_iter.next() orelse return error.MissingValue;
            result.model = try allocator.dupe(u8, val);
        } else if (std.mem.eql(u8, arg, "--config") or std.mem.eql(u8, arg, "-c")) {
            const val = arg_iter.next() orelse return error.MissingValue;
            result.config_path = try allocator.dupe(u8, val);
        } else if (std.mem.eql(u8, arg, "--agent") or std.mem.eql(u8, arg, "-a")) {
            const val = arg_iter.next() orelse return error.MissingValue;
            result.agent_name = try allocator.dupe(u8, val);
        } else if (std.mem.eql(u8, arg, "--resume")) {
            result.resume_conversation = true;
        } else if (std.mem.eql(u8, arg, "--skills-dir") or std.mem.eql(u8, arg, "-s")) {
            const val = arg_iter.next() orelse return error.MissingValue;
            result.skill_dirs = try allocator.dupe(u8, val);
        } else if (std.mem.startsWith(u8, arg, "--")) {
            return error.UnknownOption;
        } else {
            result.task = try allocator.dupe(u8, arg);
        }
    }

    return result;
}

pub fn printHelp() void {
    std.debug.print(
        \\ZigAgent v0.1.0 - Advanced CLI Agent System
        \\
        \\Usage:
        \\  zigagent [options] [task]
        \\  zigagent -i                        # Interactive mode
        \\
        \\Options:
        \\  -i, --interactive    Start interactive REPL session
        \\  -a, --agent AGENT    Deploy a named agent from agents/ dir
        \\      --resume         Resume last conversation from history
        \\  -p, --provider       Provider: deepseek | openrouter
        \\  -m, --model          Model name (e.g. deepseek-chat, gpt-4)
        \\  -c, --config         Path to config file
        \\  -s, --skills-dir     Directory containing skill definitions
        \\  -V, --verbose        Verbose output
        \\  -v, --version        Show version
        \\  -h, --help           Show this help
        \\
        \\Environment:
        \\  DEEPSEEK_API_KEY         API key for DeepSeek
        \\  OPENROUTER_API_KEY       API key for OpenRouter
        \\  ZIGAGENT_PROVIDER        Default provider
        \\  ZIGAGENT_MODEL           Default model
        \\  ZIGAGENT_SKILLS_DIR      Skills directory
        \\  ZIGAGENT_TEMPERATURE     Temperature (0.0-2.0)
        \\  ZIGAGENT_MAX_TOKENS      Max tokens per response
        \\
        \\Examples:
        \\  zigagent "Write a zig function to sort an array"
        \\  zigagent -i
        \\  zigagent -p openrouter -m anthropic/claude-3-opus "Explain zig"
        \\  zigagent -a coder "Review this code"
        \\
    , .{});
}

pub fn printVersion() void {
    std.debug.print("ZigAgent v0.1.0\n", .{});
}
