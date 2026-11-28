const std = @import("std");

const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const Edit = @This();

const max_file_bytes = 1024 * 1024;

pub const definition: llm.Tool = .{
    .name = "edit",
    .description = "Replace one part of an existing file. `old` must match " ++
        "exactly one place in the file, including whitespace. Fails if it " ++
        "matches no place or more than one.",
    .parameters =
    \\{"type":"object","properties":{"path":{"type":"string"},
    \\ "old":{"type":"string","description":"Text to replace."},
    \\ "new":{"type":"string","description":"Text to put in its place."}},
    \\ "required":["path","old","new"]}
    ,
};

pub const needs_approval = true;

path: []const u8,
old: []const u8,
new: []const u8,

pub fn summary(self: Edit, arena: std.mem.Allocator) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);

    try text.writer.writeAll(self.path);
    try writeLines(&text.writer, "- ", self.old);
    try writeLines(&text.writer, "+ ", self.new);

    return text.written();
}

pub fn run(self: Edit, context: Context, user: anytype) ![]const u8 {
    _ = user;

    const dir = std.Io.Dir.cwd();
    const content = try dir.readFileAlloc(
        context.io,
        self.path,
        context.arena,
        .limited(max_file_bytes),
    );
    const edited = try replace(context.arena, content, self.old, self.new);

    // The new content replaces the file in one step, so a failed write
    // leaves the original intact.
    const stat = try dir.statFile(context.io, self.path, .{});
    var file = try dir.createFileAtomic(context.io, self.path, .{
        .permissions = stat.permissions,
        .replace = true,
    });
    defer file.deinit(context.io);

    try file.file.writeStreamingAll(context.io, edited);
    try file.replace(context.io);

    return "ok";
}

fn replace(
    arena: std.mem.Allocator,
    content: []const u8,
    old: []const u8,
    new: []const u8,
) ![]const u8 {
    if (old.len == 0) return error.OldIsEmpty;

    const start = std.mem.find(u8, content, old) orelse
        return error.OldNotFound;
    const again = std.mem.findPos(u8, content, start + 1, old);
    if (again != null) return error.OldNotUnique;

    return std.mem.concat(arena, u8, &.{
        content[0..start],
        new,
        content[start + old.len ..],
    });
}

fn writeLines(
    writer: *std.Io.Writer,
    marker: []const u8,
    text: []const u8,
) !void {
    if (text.len == 0) return;

    var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\n"), '\n');
    while (lines.next()) |line|
        try writer.print("\n{s}{s}", .{ marker, line });
}

const testing = std.testing;

test "replace changes the only occurrence" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const edited = try replace(arena_state.allocator(), "a\nb\nc\n", "b", "x");

    try testing.expectEqualStrings("a\nx\nc\n", edited);
}

test "replace deletes text when new is empty" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const edited = try replace(arena_state.allocator(), "a\nb\nc\n", "b\n", "");

    try testing.expectEqualStrings("a\nc\n", edited);
}

test "replace fails unless old matches exactly one place" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectError(error.OldIsEmpty, replace(arena, "a", "", "x"));
    try testing.expectError(error.OldNotFound, replace(arena, "a", "b", "x"));
    try testing.expectError(error.OldNotUnique, replace(arena, "aa", "a", "x"));
    try testing.expectError(
        error.OldNotUnique,
        replace(arena, "aaa", "aa", "x"),
    );
}

test "summary lists removed and added lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const edit: Edit = .{
        .path = "a.zig",
        .old = "one\ntwo\n",
        .new = "three",
    };

    try testing.expectEqualStrings(
        "a.zig\n- one\n- two\n+ three",
        try edit.summary(arena_state.allocator()),
    );
}
