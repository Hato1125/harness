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
const Shell = @import("tools/Shell.zig");
const Fetch = @import("tools/Fetch.zig");
const Search = @import("tools/Search.zig");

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
    Shell.definition,
    Fetch.definition,
    Search.definition,
};

pub const Config = struct {
    search: Search.Config = .{},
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
    shell: Shell,
    fetch: Fetch,
    search: Search,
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

pub const max_result_bytes = 16 * 1024;

pub fn run(context: Context, call: Call, user: anytype) ![]const u8 {
    return switch (call) {
        // read and shell cut their own results and report what is left out.
        inline .read, .shell => |own| own.run(context, user),
        inline else => |tool| truncate(
            context.arena,
            try tool.run(context, user),
            max_result_bytes,
        ),
    };
}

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

    const head = headLines(result, max_bytes);

    return arena.print(
        "{s}\n[truncated: showing the first {d} of {d} bytes. " ++
            "Narrow the request to see the rest.]",
        .{
            head,
            head.len,
            result.len,
        },
    );
}

pub fn headLines(text: []const u8, max_bytes: usize) []const u8 {
    const head = prefix(text, max_bytes);
    if (head.len == text.len) return head;

    const newline = std.mem.findScalarLast(u8, head, '\n') orelse return head;

    return head[0 .. newline + 1];
}

pub fn tailLines(text: []const u8, max_bytes: usize) []const u8 {
    if (text.len <= max_bytes) return text;

    var start = text.len - max_bytes;
    while (start < text.len and text[start] & 0xc0 == 0x80) start += 1;

    const tail = text[start..];
    if (text[start - 1] == '\n') return tail;

    const newline = std.mem.findScalar(u8, tail, '\n') orelse return tail;
    if (newline + 1 == tail.len) return tail;

    return tail[newline + 1 ..];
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
    _ = Shell;
    _ = Fetch;
    _ = Search;
}

test "headLines and tailLines keep whole lines" {
    try testing.expectEqualStrings("aaa\n", headLines("aaa\nbbb\nccc\n", 6));
    try testing.expectEqualStrings("ccc\n", tailLines("aaa\nbbb\nccc\n", 6));
    try testing.expectEqualStrings(
        "bbb\nccc\n",
        tailLines("aaa\nbbb\nccc\n", 8),
    );
    try testing.expectEqualStrings("abc", headLines("abcdef", 3));
    try testing.expectEqualStrings("def", tailLines("abcdef", 3));
}

test "every tool schema is valid JSON" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    for (definitions) |definition| {
        _ = try std.json.parseFromSliceLeaky(
            std.json.Value,
            arena_state.allocator(),
            definition.parameters,
            .{},
        );
    }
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
