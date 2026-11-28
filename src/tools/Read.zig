const std = @import("std");

const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const tool = @import("../tool.zig");
const Read = @This();

const max_file_bytes = 1024 * 1024;

pub const definition: llm.Tool = .{
    .name = "read",
    .description = "Read a text file. A long result is cut and ends with a " ++
        "notice. Use offset and limit to read a range of lines.",
    .parameters =
    \\{"type":"object","properties":{"path":{"type":"string"},
    \\ "offset":{"type":"integer",
    \\  "description":"First line to read, starting at 1."},
    \\ "limit":{"type":"integer",
    \\  "description":"Maximum number of lines to read."}},
    \\ "required":["path"]}
    ,
};

pub const needs_approval = false;

path: []const u8,
offset: ?usize = null,
limit: ?usize = null,

pub fn summary(read: Read, arena: std.mem.Allocator) ![]const u8 {
    _ = arena;
    return read.path;
}

pub fn run(self: Read, context: Context, user: anytype) ![]const u8 {
    _ = user;

    const content = try std.Io.Dir.cwd().readFileAlloc(
        context.io,
        self.path,
        context.arena,
        .limited(max_file_bytes),
    );

    return excerpt(
        context.arena,
        content,
        @max(self.offset orelse 1, 1),
        @max(self.limit orelse std.math.maxInt(usize), 1),
        tool.max_result_bytes,
    );
}

/// Returns up to `limit` lines of `content` from line `first`, within
/// `max_bytes`. When part of the file is left out, a notice at the end tells
/// which lines were returned.
fn excerpt(
    arena: std.mem.Allocator,
    content: []const u8,
    first: usize,
    limit: usize,
    max_bytes: usize,
) ![]const u8 {
    const total = countLines(content);

    if (first > @max(total, 1)) {
        return arena.print(
            "[offset {d} is past the end: the file has {d} lines.]",
            .{ first, total },
        );
    }

    var start: usize = 0;
    for (1..first) |_|
        start = std.mem.findScalarPos(u8, content, start, '\n').? + 1;

    var end = start;
    var count: usize = 0;
    while (end < content.len and count < limit) : (count += 1) {
        const newline = std.mem.findScalarPos(u8, content, end, '\n');
        const next = if (newline) |index| index + 1 else content.len;
        if (next - start > max_bytes) break;

        end = next;
    }

    // Not even one line fits, so the line is returned in part.
    if (count == 0 and end < content.len) {
        const part = tool.prefix(content[start..], max_bytes);

        return arena.print(
            "{s}\n[line {d} of {d} was cut after {d} bytes.]",
            .{
                part,
                first,
                total,
                part.len,
            },
        );
    }

    if (start == 0 and end == content.len) return content;

    const lines = content[start..end];
    const separator = if (std.mem.endsWith(u8, lines, "\n")) "" else "\n";
    const last = first + count - 1;

    if (last == total) {
        return arena.print("{s}{s}[lines {d}-{d} of {d}.]", .{
            lines,
            separator,
            first,
            last,
            total,
        });
    }

    return arena.print(
        "{s}{s}[lines {d}-{d} of {d}. Continue with offset {d}.]",
        .{
            lines,
            separator,
            first,
            last,
            total,
            last + 1,
        },
    );
}

fn countLines(content: []const u8) usize {
    const newlines = std.mem.countScalar(u8, content, '\n');
    const unterminated = content.len > 0 and content[content.len - 1] != '\n';

    return newlines + @intFromBool(unterminated);
}

const testing = std.testing;
const all_lines = std.math.maxInt(usize);

fn expectExcerpt(
    expected: []const u8,
    content: []const u8,
    first: usize,
    limit: usize,
    max_bytes: usize,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const actual = try excerpt(
        arena_state.allocator(),
        content,
        first,
        limit,
        max_bytes,
    );

    try testing.expectEqualStrings(expected, actual);
}

test "excerpt returns a whole file without a notice" {
    try expectExcerpt("a\nb\n", "a\nb\n", 1, all_lines, 100);
    try expectExcerpt("a\nb", "a\nb", 1, all_lines, 100);
    try expectExcerpt("", "", 1, all_lines, 100);
}

test "excerpt returns a range of lines" {
    try expectExcerpt(
        "b\nc\n[lines 2-3 of 4. Continue with offset 4.]",
        "a\nb\nc\nd\n",
        2,
        2,
        100,
    );
    try expectExcerpt(
        "c\nd\n[lines 3-4 of 4.]",
        "a\nb\nc\nd",
        3,
        all_lines,
        100,
    );
}

test "excerpt stops before the line that exceeds the byte limit" {
    try expectExcerpt(
        "aaa\nbbb\n[lines 1-2 of 3. Continue with offset 3.]",
        "aaa\nbbb\nccc\n",
        1,
        all_lines,
        10,
    );
}

test "excerpt cuts a line longer than the byte limit" {
    try expectExcerpt(
        "aaaa\n[line 1 of 2 was cut after 4 bytes.]",
        "aaaaaaaa\nb\n",
        1,
        all_lines,
        4,
    );
}

test "excerpt reports an offset past the end" {
    try expectExcerpt(
        "[offset 5 is past the end: the file has 2 lines.]",
        "a\nb\n",
        5,
        all_lines,
        100,
    );
}
