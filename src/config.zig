const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const io_compat = @import("io_compat.zig");
const agent_def = @import("agent_def.zig");

const Config = types.Config;
const ProviderType = types.ProviderType;
const AgentDefinition = types.AgentDefinition;

fn getEnv(key: []const u8) ?[]const u8 {
    const c = @cImport({
        @cInclude("stdlib.h");
    });
    const key_z = std.fs.path.joinZ(std.heap.page_allocator, &[_][]const u8{key}) catch return null;
    defer std.heap.page_allocator.free(key_z);
    const val = c.getenv(key_z.ptr);
    if (val) |v| return std.mem.sliceTo(v, 0);
    return null;
}

pub fn loadConfig(allocator: std.mem.Allocator, config_path: ?[]const u8) !Config {
    var config: Config = .{};
    if (config_path) |path| {
        try loadConfigFromFile(allocator, path, &config);
    } else {
        try loadConfigFromDefaultPaths(allocator, &config);
    }

    try applyEnvOverrides(allocator, &config);

    if (config.agent_name) |name| {
        var loader = agent_def.AgentDefLoader.init(allocator);
        if (loader.loadAgent(config.agents_dir, name)) |def| {
            loadAgentDefIntoConfig(&config, def);
        } else |err| {
            std.debug.print("Warning: Failed to load agent '{s}': {}\n", .{ name, err });
        }
    }

    if (config.deepseek_api_key != null and config.openrouter_api_key != null) {
        // both set, keep explicit provider choice
    } else if (config.openrouter_api_key != null and config.provider == .deepseek) {
        config.provider = .openrouter;
    } else if (config.deepseek_api_key != null and config.provider == .openrouter) {
        config.provider = .deepseek;
    }

    if (config.provider == .deepseek and config.deepseek_api_key == null) {
        std.debug.print("Warning: DeepSeek API key not set. Set DEEPSEEK_API_KEY env var.\n", .{});
    }
    if (config.provider == .openrouter and config.openrouter_api_key == null) {
        std.debug.print("Warning: OpenRouter API key not set. Set OPENROUTER_API_KEY env var.\n", .{});
    }

    return config;
}

fn loadConfigFromDefaultPaths(allocator: std.mem.Allocator, config: *Config) !void {
    const home = getEnv("HOME") orelse ".";
    const xdg = getEnv("XDG_CONFIG_HOME") orelse "";

    var paths = std.array_list.Managed([]const u8).init(allocator);
    try paths.append("./zigagent.json");
    try paths.append("./zigagent.jsonc");

    const path1 = try std.fs.path.join(allocator, &[_][]const u8{ home, ".config", "zigagent", "config.json" });
    try paths.append(path1);

    if (xdg.len > 0) {
        const path2 = try std.fs.path.join(allocator, &[_][]const u8{ xdg, "zigagent", "config.json" });
        try paths.append(path2);
    }

    for (paths.items) |path| {
        loadConfigFromFile(allocator, path, config) catch continue;
        break;
    }
}

fn loadConfigFromFile(allocator: std.mem.Allocator, path: []const u8, config: *Config) !void {
    const content = io_compat.readFile(path, allocator) catch |err| {
        std.debug.print("  (skipping config file '{s}': {})\n", .{ path, err });
        return err;
    };
    defer allocator.free(content);

    const root = try json.parseFromSlice(json.Value, allocator, content, .{});
    defer root.deinit();

    const obj = root.value.object;

    if (obj.get("provider")) |p| {
        config.provider = try ProviderType.fromString(p.string);
    }
    if (obj.get("model")) |m| {
        config.model = try allocator.dupe(u8, m.string);
    }
    if (obj.get("deepseek_api_key")) |k| {
        config.deepseek_api_key = try allocator.dupe(u8, k.string);
    }
    if (obj.get("deepseek_base_url")) |u| {
        config.deepseek_base_url = try allocator.dupe(u8, u.string);
    }
    if (obj.get("openrouter_api_key")) |k| {
        config.openrouter_api_key = try allocator.dupe(u8, k.string);
    }
    if (obj.get("openrouter_base_url")) |u| {
        config.openrouter_base_url = try allocator.dupe(u8, u.string);
    }
    if (obj.get("openrouter_model")) |m| {
        config.openrouter_model = try allocator.dupe(u8, m.string);
    }
    if (obj.get("max_tokens")) |t| {
        config.max_tokens = @intCast(t.integer);
    }
    if (obj.get("temperature")) |t| {
        config.temperature = t.float;
    }
    if (obj.get("top_p")) |t| {
        config.top_p = t.float;
    }
    if (obj.get("skills_dir")) |d| {
        config.skills_dir = try allocator.dupe(u8, d.string);
    }
    if (obj.get("system_prompt")) |sp| {
        config.system_prompt = try allocator.dupe(u8, sp.string);
    }
    if (obj.get("verbose")) |v| {
        config.verbose = v == .bool and v.bool;
    }
    if (obj.get("thinking_tag")) |t| {
        config.thinking_tag = t == .bool and t.bool;
    }
    if (obj.get("max_tool_rounds")) |r| {
        config.max_tool_rounds = @intCast(r.integer);
    }
    if (obj.get("request_timeout_ms")) |t| {
        config.request_timeout_ms = @intCast(t.integer);
    }
    if (obj.get("history_file")) |h| {
        config.history_file = try allocator.dupe(u8, h.string);
    }
}

fn loadAgentDefIntoConfig(config: *Config, def: AgentDefinition) void {
    if (def.system_prompt) |sp| {
        config.system_prompt = sp;
    }
    if (def.model) |m| {
        config.model = m;
    }
    if (def.temperature) |t| {
        config.temperature = t;
    }
    if (def.max_tokens) |t| {
        config.max_tokens = t;
    }
    if (def.thinking_tag) |t| {
        config.thinking_tag = t;
    }
}

fn applyEnvOverrides(allocator: std.mem.Allocator, config: *Config) !void {
    if (getEnv("DEEPSEEK_API_KEY")) |key| {
        config.deepseek_api_key = try allocator.dupe(u8, key);
    }
    if (getEnv("OPENROUTER_API_KEY")) |key| {
        config.openrouter_api_key = try allocator.dupe(u8, key);
    }
    if (getEnv("ZIGAGENT_PROVIDER")) |p| {
        config.provider = try ProviderType.fromString(p);
    }
    if (getEnv("ZIGAGENT_MODEL")) |m| {
        config.model = try allocator.dupe(u8, m);
    }
    if (getEnv("ZIGAGENT_SKILLS_DIR")) |d| {
        config.skills_dir = try allocator.dupe(u8, d);
    }
    if (getEnv("ZIGAGENT_TEMPERATURE")) |t| {
        config.temperature = try std.fmt.parseFloat(f64, t);
    }
    if (getEnv("ZIGAGENT_MAX_TOKENS")) |t| {
        config.max_tokens = try std.fmt.parseInt(u32, t, 10);
    }
    if (getEnv("ZIGAGENT_VERBOSE")) |v| {
        config.verbose = std.mem.eql(u8, v, "true") or std.mem.eql(u8, v, "1");
    }
}
