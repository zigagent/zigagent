const std = @import("std");
const json = std.json;
const types = @import("types.zig");
const io = @import("io_compat.zig");

const ToolDefinition = types.ToolDefinition;
const ToolParameter = types.ToolParameter;
const SkillDefinition = types.SkillDefinition;

pub const SkillLoader = struct {
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) SkillLoader {
        return .{ .allocator = allocator };
    }

    pub fn loadSkillsFromDir(self: *SkillLoader, dir_path: []const u8) ![]SkillDefinition {
        var skills = std.array_list.Managed(SkillDefinition).init(self.allocator);

        if (!io.dirExists(dir_path)) {
            std.debug.print("Warning: Skills directory '{s}' does not exist\n", .{dir_path});
            return skills.toOwnedSlice();
        }

        const c = @cImport({
            @cInclude("dirent.h");
            @cInclude("stdio.h");
            @cInclude("string.h");
        });

        const path_z = try std.fs.path.joinZ(self.allocator, &[_][]const u8{dir_path});
        defer self.allocator.free(path_z);

        const dir = c.opendir(path_z.ptr) orelse {
            std.debug.print("Warning: Could not open skills directory '{s}'\n", .{dir_path});
            return skills.toOwnedSlice();
        };
        defer _ = c.closedir(dir);

        while (true) {
            const entry = c.readdir(dir) orelse break;
            const name = std.mem.sliceTo(@as([*c]u8, &entry.*.d_name[0]), @as(u8, 0));
            if (entry.*.d_type != c.DT_DIR) continue;
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;

            const skill_dir_path = try std.fs.path.join(self.allocator, &[_][]const u8{ dir_path, name });
            defer self.allocator.free(skill_dir_path);

            const skill = self.loadSkillFromDir(skill_dir_path) catch |err| {
                std.debug.print("Warning: Failed to load skill '{s}': {}\n", .{ name, err });
                continue;
            };
            try skills.append(skill);
        }

        return skills.toOwnedSlice();
    }

    pub fn loadSkillFromDir(self: *SkillLoader, dir_path: []const u8) !SkillDefinition {
        const json_path = try std.fs.path.join(self.allocator, &[_][]const u8{ dir_path, "skill.json" });
        defer self.allocator.free(json_path);

        const json_content = io.readFile(json_path, self.allocator) catch {
            return self.loadSkillFromZigFile(dir_path);
        };
        defer self.allocator.free(json_content);

        return self.parseSkillJSON(json_content);
    }

    fn loadSkillFromZigFile(_: *SkillLoader, _: []const u8) !SkillDefinition {
        return error.SkillNotFound;
    }

    fn parseSkillJSON(self: *SkillLoader, json_content: []const u8) !SkillDefinition {
        const root = try json.parseFromSlice(json.Value, self.allocator, json_content, .{});
        defer root.deinit();

        const obj = root.value.object;

        const name = obj.get("name").?.string;
        const description = obj.get("description").?.string;
        const version = if (obj.get("version")) |v| v.string else "1.0.0";
        const system_prompt = if (obj.get("system_prompt")) |sp| blk: {
            break :blk try self.allocator.dupe(u8, sp.string);
        } else null;

        const tools_val = obj.get("tools") orelse return SkillDefinition{
            .name = try self.allocator.dupe(u8, name),
            .description = try self.allocator.dupe(u8, description),
            .version = try self.allocator.dupe(u8, version),
            .tools = &[_]ToolDefinition{},
            .system_prompt = system_prompt,
        };

        var tools = std.array_list.Managed(ToolDefinition).init(self.allocator);

        for (tools_val.array.items) |tool_val| {
            const tool_obj = tool_val.object;
            const tool_name = tool_obj.get("name").?.string;
            const tool_desc = tool_obj.get("description").?.string;
            const handler_name = if (tool_obj.get("handler")) |h| h.string else "";

            var params = std.array_list.Managed(ToolParameter).init(self.allocator);
            if (tool_obj.get("parameters")) |params_val| {
                for (params_val.array.items) |param_val| {
                    const p_obj = param_val.object;
                    const param = ToolParameter{
                        .name = try self.allocator.dupe(u8, p_obj.get("name").?.string),
                        .type = try self.allocator.dupe(u8, if (p_obj.get("type")) |t| t.string else "string"),
                        .description = try self.allocator.dupe(u8, if (p_obj.get("description")) |d| d.string else ""),
                        .required = if (p_obj.get("required")) |r| r == .bool and r.bool else false,
                        .enum_values = null,
                    };
                    try params.append(param);
                }
            }

            const handler = findBuiltinHandler(handler_name) orelse {
                std.debug.print("Warning: Unknown handler '{s}' for tool '{s}'\n", .{ handler_name, tool_name });
                continue;
            };

            try tools.append(ToolDefinition{
                .name = try self.allocator.dupe(u8, tool_name),
                .description = try self.allocator.dupe(u8, tool_desc),
                .parameters = try params.toOwnedSlice(),
                .handler = handler,
            });
        }

        return SkillDefinition{
            .name = try self.allocator.dupe(u8, name),
            .description = try self.allocator.dupe(u8, description),
            .version = try self.allocator.dupe(u8, version),
            .tools = try tools.toOwnedSlice(),
            .system_prompt = system_prompt,
        };
    }
};

fn findBuiltinHandler(_: []const u8) ?*const fn (ctx: *anyopaque, args: json.Value, allocator: std.mem.Allocator) anyerror![]const u8 {
    return null;
}
