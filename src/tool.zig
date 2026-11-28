const std = @import("std");
const Context = @import("Context.zig");
const llm = @import("llm.zig");
const Read = @import("tools/Read.zig");
const Create = @import("tools/Create.zig");
const Write = @import("tools/Write.zig");
const Edit = @import("tools/Edit.zig");
const Ask = @import("tools/Ask.zig");
const List = @import("tools/List.zig");
const Diff = @import("tools/Diff.zig");
const Find = @import("tools/Find.zig");
const Grep = @import("tools/Grep.zig");

pub const definitions = [_]llm.Tool{
    Read.definition,
    Create.definition,
    Write.definition,
    Edit.definition,
    Ask.definition,
    List.definition,
    Diff.definition,
    Find.definition,
    Grep.definition,
};

pub const Call = union(enum) {
    read: Read,
    create: Create,
    write: Write,
    edit: Edit,
    ask: Ask,
    list: List,
    diff: Diff,
    find: Find,
    grep: Grep,
};

pub fn parse(
    arena: std.mem.Allocator,
    name: []const u8,
    arguments_json: []const u8,
) !Call {
    const info = @typeInfo(Call).@"union";

    inline for (info.field_names, info.field_types) |tool_name, Arguments| {
        if (std.mem.eql(u8, name, tool_name)) {
            const arguments = try parseArguments(
                Arguments,
                arena,
                arguments_json,
            );
            return @unionInit(Call, tool_name, arguments);
        }
    }

    return error.UnknownTool;
}

pub fn needsApproval(call: Call) bool {
    return switch (call) {
        inline else => |tool| @TypeOf(tool).needs_approval,
    };
}

pub fn summary(arena: std.mem.Allocator, call: Call) ![]const u8 {
    return switch (call) {
        inline else => |tool| tool.summary(arena),
    };
}

/// Tool results longer than this are cut before they enter the conversation.
pub const max_result_bytes = 16 * 1024;

pub fn run(context: Context, call: Call, user: anytype) ![]const u8 {
    return switch (call) {
        // read cuts its own result and reports the lines it returned.
        .read => |read| read.run(context, user),
        inline else => |tool| truncate(
            context.arena,
            try tool.run(context, user),
            max_result_bytes,
        ),
    };
}

/// Returns the longest prefix of `text` within `max_bytes` that does not end
/// inside a UTF-8 character.
pub fn prefix(text: []const u8, max_bytes: usize) []const u8 {
    if (text.len <= max_bytes) return text;

    var end = max_bytes;
    while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;

    return text[0..end];
}

fn truncate(
    arena: std.mem.Allocator,
    result: []const u8,
    max_bytes: usize,
) ![]const u8 {
    if (result.len <= max_bytes) return result;

    const head = prefix(result, max_bytes);
    const newline = std.mem.findScalarLast(u8, head, '\n');
    const end = if (newline) |index| index + 1 else head.len;

    return arena.print(
        "{s}\n[truncated: showing the first {d} of {d} bytes. " ++
            "Narrow the request to see the rest.]",
        .{
            result[0..end],
            end,
            result.len,
        },
    );
}

fn parseArguments(
    comptime Arguments: type,
    arena: std.mem.Allocator,
    arguments_json: []const u8,
) !Arguments {
    return std.json.parseFromSliceLeaky(
        Arguments,
        arena,
        arguments_json,
        .{ .ignore_unknown_fields = true },
    );
}

const testing = std.testing;

test {
    _ = Read;
    _ = Edit;
}

test "prefix does not split a UTF-8 character" {
    try testing.expectEqualStrings("あ", prefix("あい", 4));
    try testing.expectEqualStrings("ab", prefix("abc", 2));
    try testing.expectEqualStrings("abc", prefix("abc", 10));
}

test "truncate keeps a result within the limit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const result = try truncate(arena_state.allocator(), "aaa\nbbb\n", 10);

    try testing.expectEqualStrings("aaa\nbbb\n", result);
}

test "truncate cuts after the last full line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const result = try truncate(
        arena_state.allocator(),
        "aaa\nbbb\nccc\n",
        10,
    );

    try testing.expectEqualStrings(
        "aaa\nbbb\n\n[truncated: showing the first 8 of 12 bytes. " ++
            "Narrow the request to see the rest.]",
        result,
    );
}
