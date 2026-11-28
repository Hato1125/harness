const std = @import("std");

const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const Fetch = @This();

const max_page_bytes = 1024 * 1024;

const block_tags = "p div br li ul ol tr td th table h1 h2 h3 h4 h5 h6 " ++
    "title section article header footer nav pre blockquote";

const entities = [_][2][]const u8{
    .{ "&amp;", "&" },
    .{ "&lt;", "<" },
    .{ "&gt;", ">" },
    .{ "&quot;", "\"" },
    .{ "&#39;", "'" },
    .{ "&nbsp;", " " },
};

pub const definition: llm.Tool = .{
    .name = "fetch",
    .description = "Fetch a web page over HTTP or HTTPS and return its " ++
        "content. HTML is reduced to plain text.",
    .parameters =
    \\{"type":"object","properties":{"url":{"type":"string"}},
    \\ "required":["url"]}
    ,
};

pub const needs_approval = true;

url: []const u8,

pub fn summary(self: Fetch, arena: std.mem.Allocator) ![]const u8 {
    _ = arena;

    return self.url;
}

pub fn run(self: Fetch, context: Context, user: anytype) ![]const u8 {
    _ = user;

    const arena = context.arena;
    var body: std.Io.Writer = .fixed(try arena.alloc(u8, max_page_bytes));

    // A full buffer cuts a long page short, and its start is still useful.
    const status = if (context.client.fetch(.{
        .location = .{ .url = self.url },
        .response_writer = &body,
    })) |result| result.status else |err| switch (err) {
        error.WriteFailed => .ok,
        else => |e| return e,
    };

    const page = wholeCharacters(body.buffered());
    const text = if (isHtml(page)) try plainText(arena, page) else page;

    // Invalid UTF-8 would make every later request to the model fail.
    if (!std.unicode.utf8ValidateSlice(text)) return error.NotUtf8;
    if (status == .ok) return text;

    return arena.print("[HTTP {d}]\n{s}", .{ @backingInt(status), text });
}

fn wholeCharacters(page: []const u8) []const u8 {
    if (page.len < max_page_bytes) return page;

    var end = page.len;
    while (end > 0 and page[end - 1] >= 0x80) end -= 1;

    return page[0..end];
}

fn isHtml(page: []const u8) bool {
    const start = page[0..@min(page.len, 1024)];

    return std.ascii.findIgnoreCase(start, "<html") != null or
        std.ascii.findIgnoreCase(start, "<!doctype html") != null;
}

fn plainText(arena: std.mem.Allocator, html: []const u8) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    var gap: Gap = .none;
    var index: usize = 0;

    while (index < html.len) {
        const rest = html[index..];

        if (rest[0] == '<') {
            if (isBlock(rest)) gap = .line;
            index += tagLength(rest);
            continue;
        }

        if (std.ascii.isWhitespace(rest[0])) {
            if (gap == .none) gap = .space;
            index += 1;
            continue;
        }

        if (gap != .none and text.written().len > 0)
            try text.writer.writeByte(if (gap == .line) '\n' else ' ');
        gap = .none;

        const entity = entityAt(rest) orelse .{ rest[0..1], rest[0..1] };
        try text.writer.writeAll(entity[1]);
        index += entity[0].len;
    }

    return text.written();
}

const Gap = enum {
    line,
    none,
    space,
};

fn isBlock(tag: []const u8) bool {
    const start: usize = if (std.mem.startsWith(u8, tag, "</")) 2 else 1;
    var end = start;
    while (end < tag.len and std.ascii.isAlphanumeric(tag[end])) end += 1;

    var names = std.mem.tokenizeScalar(u8, block_tags, ' ');
    while (names.next()) |name|
        if (std.ascii.eqlIgnoreCase(name, tag[start..end])) return true;

    return false;
}

fn tagLength(tag: []const u8) usize {
    if (std.mem.startsWith(u8, tag, "<!--")) return through(tag, "-->");
    if (std.ascii.startsWithIgnoreCase(tag, "<script"))
        return through(tag, "</script>");
    if (std.ascii.startsWithIgnoreCase(tag, "<style"))
        return through(tag, "</style>");

    return through(tag, ">");
}

fn through(text: []const u8, marker: []const u8) usize {
    const start = std.ascii.findIgnoreCase(text, marker) orelse
        return text.len;

    return start + marker.len;
}

fn entityAt(text: []const u8) ?[2][]const u8 {
    for (entities) |entity|
        if (std.mem.startsWith(u8, text, entity[0])) return entity;

    return null;
}

const testing = std.testing;

fn expectPlainText(expected: []const u8, html: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const text = try plainText(arena_state.allocator(), html);

    try testing.expectEqualStrings(expected, text);
}

test "plainText drops tags and keeps block boundaries" {
    try expectPlainText(
        "Title\nHello world\nnext",
        "<html><h1>Title</h1>\n<p>Hello   <b>world</b></p><p>next</p></html>",
    );
}

test "plainText drops scripts, styles, and comments" {
    try expectPlainText(
        "a b",
        "a<script>var x = '<p>';</script><STYLE>p{}</STYLE><!-- <p> --> b",
    );
}

test "plainText decodes common entities" {
    try expectPlainText("a & b < c", "a &amp; b &lt; c");
}

test "isHtml looks at the start of the page" {
    try testing.expect(isHtml("<!DOCTYPE html><html>"));
    try testing.expect(isHtml("\n<HTML lang=\"ja\">"));
    try testing.expect(!isHtml("{\"key\": \"<p>\"}"));
}
