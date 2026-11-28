const std = @import("std");

const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const Search = @This();

const default_url = "http://127.0.0.1:8888";
const max_results = 8;

pub const definition: llm.Tool = .{
    .name = "search",
    .description = "Search the web and return the title, URL, and snippet " ++
        "of the top results. Use fetch to read a result.",
    .parameters =
    \\{"type":"object","properties":{"query":{"type":"string"}},
    \\ "required":["query"]}
    ,
};

pub const needs_approval = false;

pub const Config = struct {
    url: ?[]const u8 = null,
};

query: []const u8,

pub fn summary(self: Search, arena: std.mem.Allocator) ![]const u8 {
    _ = arena;

    return self.query;
}

pub fn run(self: Search, context: Context, user: anytype) ![]const u8 {
    _ = user;

    const arena = context.arena;
    const base = context.tools.search.url orelse
        context.env.get("SEARXNG_URL") orelse
        default_url;

    var body: std.Io.Writer.Allocating = .init(arena);
    const result = try context.client.fetch(.{
        .location = .{ .url = try searchUrl(arena, base, self.query) },
        .response_writer = &body.writer,
    });

    // SearXNG answers 403 unless the json format is enabled in its settings.
    if (result.status != .ok) return error.SearchFailed;

    return format(arena, body.written());
}

const Response = struct {
    results: []const Result = &.{},

    const Result = struct {
        title: ?[]const u8 = null,
        url: ?[]const u8 = null,
        content: ?[]const u8 = null,
    };
};

fn searchUrl(
    arena: std.mem.Allocator,
    base: []const u8,
    query: []const u8,
) ![]const u8 {
    var url: std.Io.Writer.Allocating = .init(arena);

    try url.writer.print("{s}/search?format=json&q=", .{
        std.mem.trimEnd(u8, base, "/"),
    });
    try std.Uri.Component.percentEncode(&url.writer, query, isUnreserved);

    return url.written();
}

fn isUnreserved(char: u8) bool {
    return std.ascii.isAlphanumeric(char) or
        std.mem.findScalar(u8, "-._~", char) != null;
}

fn format(arena: std.mem.Allocator, json_text: []const u8) ![]const u8 {
    const response = try std.json.parseFromSliceLeaky(
        Response,
        arena,
        json_text,
        .{ .ignore_unknown_fields = true },
    );
    const count = @min(response.results.len, max_results);
    if (count == 0) return "no results";

    var text: std.Io.Writer.Allocating = .init(arena);
    for (response.results[0..count]) |result| {
        try text.writer.print("{s}\n{s}\n{s}\n\n", .{
            result.title orelse "",
            result.url orelse "",
            result.content orelse "",
        });
    }

    return text.written();
}

const testing = std.testing;

test "searchUrl encodes the query" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const url = try searchUrl(
        arena_state.allocator(),
        "http://localhost:8888/",
        "a b&c=天",
    );

    try testing.expectEqualStrings(
        "http://localhost:8888/search?format=json&q=a%20b%26c%3D%E5%A4%A9",
        url,
    );
}

test "format lists the title, URL, and snippet of each result" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectEqualStrings(
        "Zig\nhttps://ziglang.org\nA language.\n\n" ++
            "No snippet\nhttps://a.test\n\n\n",
        try format(arena,
            \\{"query":"zig","results":[
            \\ {"title":"Zig","url":"https://ziglang.org",
            \\  "content":"A language."},
            \\ {"title":"No snippet","url":"https://a.test","content":null}]}
        ),
    );
    try testing.expectEqualStrings(
        "no results",
        try format(arena, "{\"results\":[]}"),
    );
}
