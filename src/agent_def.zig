const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const io = @import("io_compat.zig");

// Define the public API for agent definitions,
// re-exporting the AgentDefinition type and providing a loader for it.
const AgentDefinition = types.AgentDefinition;

// AgentDefLoader is responsible for loading agent
// definitions from JSON files on disk.
pub const AgentDefLoader = struct {
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) AgentDefLoader {
        return .{ .allocator = allocator };
    }

    pub fn loadAgent(self: *AgentDefLoader, agents_dir: []const u8, name: []const u8) !AgentDefinition {
        const path = try std.fs.path.join(self.allocator, &[_][]const u8{ agents_dir, name, "agent.json" });
        defer self.allocator.free(path);

        const content = try io.readFile(path, self.allocator);
        defer self.allocator.free(content);

        const root = try json.parseFromSlice(json.Value, self.allocator, content, .{});
        defer root.deinit();

        const obj = root.value.object;

        const agent_name = obj.get("name").?.string;
        const description = obj.get("description").?.string;
        const version = if (obj.get("version")) |v| v.string else "1.0.0";
        const system_prompt = if (obj.get("system_prompt")) |sp|
            try self.allocator.dupe(u8, sp.string)
        else
            null;
        const model = if (obj.get("model")) |m| try self.allocator.dupe(u8, m.string) else null;

        const temperature = if (obj.get("temperature")) |t| t.float else null;
        const max_tokens = if (obj.get("max_tokens")) |t| @as(u32, @intCast(t.integer)) else null;
        const thinking_tag = if (obj.get("thinking_tag")) |t| t == .bool and t.bool else null;

        var skills = std.array_list.Managed([]const u8).init(self.allocator);
        if (obj.get("skills")) |s| {
            for (s.array.items) |item| {
                try skills.append(try self.allocator.dupe(u8, item.string));
            }
        }

        var tools = std.array_list.Managed([]const u8).init(self.allocator);
        if (obj.get("tools")) |t| {
            for (t.array.items) |item| {
                try tools.append(try self.allocator.dupe(u8, item.string));
            }
        }

        return AgentDefinition{
            .name = try self.allocator.dupe(u8, agent_name),
            .description = try self.allocator.dupe(u8, description),
            .version = try self.allocator.dupe(u8, version),
            .system_prompt = system_prompt,
            .model = model,
            .skills = try skills.toOwnedSlice(),
            .tools = try tools.toOwnedSlice(),
            .temperature = temperature,
            .max_tokens = max_tokens,
            .thinking_tag = thinking_tag,
        };
    }
};
