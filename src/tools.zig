const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const io = @import("io_compat.zig");

const ToolDefinition = types.ToolDefinition;
const ToolParameter = types.ToolParameter;

pub const ToolContext = struct {
    allocator: std.mem.Allocator,
    cwd: []const u8,
    allow_fs_write: bool = false,
    allow_exec: bool = false,
    allow_net: bool = true,
    verbose: bool = false,
};

pub fn getBuiltinTools(allocator: std.mem.Allocator) ![]ToolDefinition {
    var tools = std.array_list.Managed(ToolDefinition).init(allocator);

    try tools.append(.{
        .name = "read_file",
        .description = "Read the contents of a file at the specified path",
        .parameters = &.{
            .{ .name = "path", .type = "string", .description = "Path to the file to read", .required = true },
        },
        .handler = &handleReadFile,
    });

    try tools.append(.{
        .name = "write_file",
        .description = "Write content to a file at the specified path. Creates parent directories if needed.",
        .parameters = &.{
            .{ .name = "path", .type = "string", .description = "Path to the file to write", .required = true },
            .{ .name = "content", .type = "string", .description = "Content to write to the file", .required = true },
        },
        .handler = &handleWriteFile,
    });

    try tools.append(.{
        .name = "edit_file",
        .description = "Edit a file by replacing text. Uses exact string matching for old_string.",
        .parameters = &.{
            .{ .name = "path", .type = "string", .description = "Path to the file to edit", .required = true },
            .{ .name = "old_string", .type = "string", .description = "Text to replace", .required = true },
            .{ .name = "new_string", .type = "string", .description = "Replacement text", .required = true },
        },
        .handler = &handleEditFile,
    });

    try tools.append(.{
        .name = "list_files",
        .description = "List files in a directory",
        .parameters = &.{
            .{ .name = "path", .type = "string", .description = "Directory path", .required = true },
            .{ .name = "pattern", .type = "string", .description = "Optional glob pattern to filter files (e.g. *.zig)", .required = false },
        },
        .handler = &handleListFiles,
    });

    try tools.append(.{
        .name = "grep_search",
        .description = "Search for a pattern in files within a directory",
        .parameters = &.{
            .{ .name = "pattern", .type = "string", .description = "Regex pattern to search for", .required = true },
            .{ .name = "path", .type = "string", .description = "Directory to search in", .required = false },
            .{ .name = "include", .type = "string", .description = "File pattern filter (e.g. *.zig)", .required = false },
        },
        .handler = &handleGrepSearch,
    });

    try tools.append(.{
        .name = "execute_command",
        .description = "Execute a shell command and return its output",
        .parameters = &.{
            .{ .name = "command", .type = "string", .description = "Command to execute", .required = true },
            .{ .name = "timeout_ms", .type = "number", .description = "Timeout in milliseconds", .required = false },
        },
        .handler = &handleExecuteCommand,
    });

    try tools.append(.{
        .name = "web_fetch",
        .description = "Fetch content from a URL",
        .parameters = &.{
            .{ .name = "url", .type = "string", .description = "URL to fetch", .required = true },
        },
        .handler = &handleWebFetch,
    });

    try tools.append(.{
        .name = "think",
        .description = "Use this tool to reason through complex problems step by step. The output is not visible to the user but helps guide your reasoning.",
        .parameters = &.{
            .{ .name = "thought", .type = "string", .description = "Your step-by-step reasoning", .required = true },
        },
        .handler = &handleThink,
    });

    try tools.append(.{
        .name = "finish",
        .description = "Call this when you have completed the task and have a final answer for the user",
        .parameters = &.{
            .{ .name = "result", .type = "string", .description = "The final result or answer", .required = true },
        },
        .handler = &handleFinish,
    });

    try tools.append(.{
        .name = "launch_agent",
        .description = "Launch a subagent to perform a specialized task (e.g., research, exploration, code analysis). The subagent runs independently and returns results.",
        .parameters = &.{
            .{ .name = "agent_type", .type = "string", .description = "Type of agent: 'explorer' (fast codebase research), 'task' (command execution), 'general' (complex multi-step work), 'researcher' (web research)", .required = true },
            .{ .name = "task_name", .type = "string", .description = "Short name for this agent launch (e.g., 'find-auth-module', 'test-runner')", .required = true },
            .{ .name = "prompt", .type = "string", .description = "Detailed task description with full context. The agent is stateless, so include all necessary information.", .required = true },
        },
        .handler = &handleLaunchAgent,
    });

    return tools.toOwnedSlice();
}

fn getContext(ctx: *anyopaque) *ToolContext {
    return @ptrCast(@alignCast(ctx));
}

fn handleReadFile(_: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const path = args.object.get("path").?.string;
    const content = io.readFile(path, allocator) catch |err| {
        return try std.fmt.allocPrint(allocator, "Error reading file '{s}': {}", .{ path, err });
    };
    if (content.len > 100000) {
        return try std.fmt.allocPrint(allocator, "File too large ({d} bytes). Showing first 100000:\n{s}", .{ content.len, content[0..100000] });
    }
    return content;
}

fn handleWriteFile(ctx: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const tc = getContext(ctx);
    if (!tc.allow_fs_write) {
        return try allocator.dupe(u8, "Error: File write operations are disabled. Enable with --allow-fs-write flag.");
    }
    const path = args.object.get("path").?.string;
    const content = args.object.get("content").?.string;

    const dir_path = std.fs.path.dirname(path) orelse ".";
    if (dir_path.len > 0 and !std.mem.eql(u8, dir_path, ".")) {
        io.ensureDir(dir_path) catch {};
    }

    io.writeFile(path, content) catch |err| {
        return try std.fmt.allocPrint(allocator, "Error writing file '{s}': {}", .{ path, err });
    };

    return try std.fmt.allocPrint(allocator, "Successfully wrote {d} bytes to '{s}'", .{ content.len, path });
}

fn handleEditFile(ctx: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const tc = getContext(ctx);
    if (!tc.allow_fs_write) {
        return try allocator.dupe(u8, "Error: File edit operations are disabled.");
    }
    const path = args.object.get("path").?.string;
    const old_string = args.object.get("old_string").?.string;
    const new_string = args.object.get("new_string").?.string;

    const content = io.readFile(path, allocator) catch |err| {
        return try std.fmt.allocPrint(allocator, "Error reading file '{s}': {}", .{ path, err });
    };
    defer allocator.free(content);

    const index = std.mem.indexOf(u8, content, old_string) orelse {
        return try std.fmt.allocPrint(allocator, "Error: Could not find old_string in file '{s}'", .{path});
    };

    var result = std.array_list.Managed(u8).init(allocator);
    try result.appendSlice(content[0..index]);
    try result.appendSlice(new_string);
    try result.appendSlice(content[index + old_string.len..]);

    io.writeFile(path, result.items) catch |err| {
        return try std.fmt.allocPrint(allocator, "Error writing file: {}", .{err});
    };

    return try std.fmt.allocPrint(allocator, "Successfully edited '{s}' (replaced {d} chars with {d} chars)", .{ path, old_string.len, new_string.len });
}

fn handleListFiles(_: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const c = @cImport({
        @cInclude("dirent.h");
        @cInclude("stdio.h");
        @cInclude("string.h");
    });

    const path = args.object.get("path").?.string;
    _ = if (args.object.get("pattern")) |p| p.string else "";

    const path_z = try std.fs.path.joinZ(allocator, &[_][]const u8{path});
    defer allocator.free(path_z);

    const dir = c.opendir(path_z.ptr) orelse {
        return try std.fmt.allocPrint(allocator, "Error opening directory '{s}'", .{path});
    };
    defer _ = c.closedir(dir);

    var result = std.array_list.Managed(u8).init(allocator);
    var count: u32 = 0;

    while (true) {
        const entry = c.readdir(dir) orelse break;
        if (count > 0) try result.append('\n');
        const name = std.mem.sliceTo(@as([*c]u8, &entry.*.d_name[0]), @as(u8, 0));
        if (entry.*.d_type == c.DT_DIR) {
            try result.appendSlice(name);
            try result.append('/');
        } else {
            try result.appendSlice(name);
        }
        count += 1;
        if (count >= 1000) {
            try result.appendSlice("\n... (truncated at 1000 entries)");
            break;
        }
    }

    if (result.items.len == 0) {
        return try std.fmt.allocPrint(allocator, "Empty directory: '{s}'", .{path});
    }
    return result.toOwnedSlice();
}

fn handleGrepSearch(ctx: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const tc = getContext(ctx);
    const pattern = args.object.get("pattern").?.string;
    const search_path = if (args.object.get("path")) |p| p.string else tc.cwd;

    const cmd = try std.fmt.allocPrint(allocator, "grep -rn '{s}' '{s}' 2>/dev/null | head -200", .{ pattern, search_path });
    defer allocator.free(cmd);

    const c = @cImport({
        @cInclude("stdio.h");
        @cInclude("stdlib.h");
        @cInclude("string.h");
    });

    const stream = c.popen(cmd.ptr, "r") orelse {
        return try std.fmt.allocPrint(allocator, "Error: Failed to execute grep", .{});
    };

    var result = std.array_list.Managed(u8).init(allocator);

    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = c.fread(&chunk, 1, chunk.len, stream);
        if (n == 0) break;
        try result.appendSlice(chunk[0..n]);
    }

    _ = c.pclose(stream);

    if (result.items.len == 0) {
        return try std.fmt.allocPrint(allocator, "No matches found for '{s}' in {s}", .{ pattern, search_path });
    }

    return result.toOwnedSlice();
}

fn handleExecuteCommand(ctx: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const tc = getContext(ctx);
    if (!tc.allow_exec) {
        return try allocator.dupe(u8, "Error: Command execution is disabled. Enable with --allow-exec flag.");
    }

    const c = @cImport({
        @cInclude("stdio.h");
        @cInclude("stdlib.h");
        @cInclude("string.h");
    });

    const command = args.object.get("command").?.string;
    const cmd = try std.fmt.allocPrint(allocator, "{s} 2>&1", .{command});
    defer allocator.free(cmd);

    const stream = c.popen(cmd.ptr, "r") orelse {
        return try allocator.dupe(u8, "Error: Failed to execute command");
    };

    var buf = std.array_list.Managed(u8).init(allocator);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = c.fread(&chunk, 1, chunk.len, stream);
        if (n == 0) break;
        try buf.appendSlice(chunk[0..n]);
    }

    const exit_code = c.pclose(stream);
    const result = if (buf.items.len > 0)
        try std.fmt.allocPrint(allocator, "Exit code: {d}\n\n{s}", .{ @as(i32, @intCast(exit_code)), buf.items })
    else
        try std.fmt.allocPrint(allocator, "Exit code: {d}", .{@as(i32, @intCast(exit_code))});
    return result;
}

fn handleWebFetch(_: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const url = args.object.get("url").?.string;

    const c = @cImport({
        @cInclude("stdio.h");
        @cInclude("stdlib.h");
        @cInclude("string.h");
    });

    const cmd = try std.fmt.allocPrint(allocator, "curl -s -L '{s}'", .{url});
    defer allocator.free(cmd);

    const stream = c.popen(cmd.ptr, "r") orelse {
        return try allocator.dupe(u8, "Error: Failed to execute curl");
    };
    defer _ = c.pclose(stream);

    var buf = std.array_list.Managed(u8).init(allocator);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = c.fread(&chunk, 1, chunk.len, stream);
        if (n == 0) break;
        try buf.appendSlice(chunk[0..n]);
        if (buf.items.len > 5 * 1024 * 1024) {
            try buf.appendSlice("\n... (truncated at 5MB)");
            break;
        }
    }

    if (buf.items.len == 0) {
        return try allocator.dupe(u8, "Error: Empty response from server");
    }

    return buf.toOwnedSlice();
}

fn handleThink(_: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const thought = args.object.get("thought").?.string;
    return try std.fmt.allocPrint(allocator, "Thought recorded: {s}", .{thought});
}

fn handleFinish(_: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const result = args.object.get("result").?.string;
    return try std.fmt.allocPrint(allocator, "TASK COMPLETE: {s}", .{result});
}

fn handleLaunchAgent(_: *anyopaque, args: json.Value, allocator: std.mem.Allocator) ![]const u8 {
    const agent_type = args.object.get("agent_type").?.string;
    const task_name = args.object.get("task_name").?.string;
    const prompt = args.object.get("prompt").?.string;

    const c = @cImport({
        @cInclude("stdio.h");
        @cInclude("stdlib.h");
        @cInclude("string.h");
    });

    var escaped_prompt = std.array_list.Managed(u8).init(allocator);
    for (prompt) |ch| {
        if (ch == '"') {
            try escaped_prompt.appendSlice("\\\"");
        } else if (ch == '\\') {
            try escaped_prompt.appendSlice("\\\\");
        } else if (ch == '\n') {
            try escaped_prompt.appendSlice("\\n");
        } else if (ch == '\r') {
            try escaped_prompt.appendSlice("\\r");
        } else {
            try escaped_prompt.append(ch);
        }
    }

    // Try to use full path to zigagent binary, fallback to PATH
    const zigagent_path = "./zig-out/bin/zigagent";

    const cmd = try std.fmt.allocPrint(allocator, "{s} --task \"{s}\" 2>&1", .{ zigagent_path, escaped_prompt.items });
    defer allocator.free(cmd);
    defer escaped_prompt.deinit();

    const stream = c.popen(cmd.ptr, "r") orelse {
        return try std.fmt.allocPrint(allocator, "Error: Failed to launch {s} agent '{s}'", .{ agent_type, task_name });
    };

    var buf = std.array_list.Managed(u8).init(allocator);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = c.fread(&chunk, 1, chunk.len, stream);
        if (n == 0) break;
        try buf.appendSlice(chunk[0..n]);
        if (buf.items.len > 10 * 1024 * 1024) {
            try buf.appendSlice("\n... (truncated at 10MB)");
            break;
        }
    }

    const exit_code = c.pclose(stream);

    return try std.fmt.allocPrint(allocator,
        \\═══════════════════════════════════════════════════════
        \\🤖 Agent '{s}' ({s}) - Exit Code: {d}
        \\═══════════════════════════════════════════════════════
        \\{s}
        \\═══════════════════════════════════════════════════════
    , .{ task_name, agent_type, @as(i32, @intCast(exit_code)), buf.items });
}
