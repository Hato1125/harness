const std = @import("std");

const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const Grep = @This();

pub const definition: llm.Tool = .{
    .name = "grep",
    .description = "Search file contents for a regular expression. Returns " ++
        "matching lines as path:line:text. Hidden files and files ignored " ++
        "by .gitignore are skipped.",
    .parameters =
    \\{"type":"object","properties":{
    \\ "pattern":{"type":"string","description":"Regular expression."},
    \\ "path":{"type":"string",
    \\  "description":"File or directory. Defaults to the current directory."}},
    \\ "required":["pattern"]}
    ,
};

pub const needs_approval = false;

pattern: []const u8,
path: []const u8 = ".",

pub fn summary(self: Grep, arena: std.mem.Allocator) ![]const u8 {
    return arena.print("{s} in {s}", .{ self.pattern, self.path });
}

pub fn run(self: Grep, context: Context, user: anytype) ![]const u8 {
    _ = user;

    // -e and -- keep a pattern or path that starts with "-" from being read
    // as an option.
    const result = try std.process.run(context.arena, context.io, .{
        .argv = &.{
            "rg",
            "--line-number",
            "--with-filename",
            "--no-heading",
            "--color=never",
            "--sort=path",
            "--max-columns=200",
            "--max-columns-preview",
            "-e",
            self.pattern,
            "--",
            self.path,
        },
    });

    // rg prints nothing when no line matches.
    if (result.stdout.len == 0 and result.stderr.len == 0) return "no matches";

    return std.mem.concat(context.arena, u8, &.{
        result.stdout,
        result.stderr,
    });
}
