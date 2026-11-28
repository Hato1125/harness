const std = @import("std");
const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const Write = @This();

pub const definition: llm.Tool = .{
    .name = "write",
    .description = "Overwrite an existing file with new content.",
    .parameters =
    \\{"type":"object","properties":{"path":{"type":"string"},
    \\ "content":{"type":"string"}},"required":["path","content"]}
    ,
};

pub const needs_approval = true;

path: []const u8,
content: []const u8,

pub fn summary(write: Write, arena: std.mem.Allocator) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s} ({d} bytes)", .{
        write.path, write.content.len,
    });
}

pub fn run(write: Write, context: Context, user: anytype) ![]const u8 {
    _ = user;
    const dir = std.Io.Dir.cwd();

    // The new content replaces the file in one step, so a failed write
    // leaves the original intact.
    const stat = try dir.statFile(context.io, write.path, .{});
    var file = try dir.createFileAtomic(context.io, write.path, .{
        .permissions = stat.permissions,
        .replace = true,
    });
    defer file.deinit(context.io);

    try file.file.writeStreamingAll(context.io, write.content);
    try file.replace(context.io);

    return "ok";
}
