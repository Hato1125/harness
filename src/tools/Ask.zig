const std = @import("std");
const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const Ask = @This();

pub const definition: llm.Tool = .{
    .name = "ask",
    .description = "Ask the user about a preference or a decision that " ++
        "only they can make, and return the answer. The user is not a " ++
        "source of technical knowledge: do not ask how to do something.",
    .parameters =
    \\{"type":"object","properties":{"question":{"type":"string"}},
    \\ "required":["question"]}
    ,
};

pub const needs_approval = false;

question: []const u8,

pub fn summary(ask: Ask, arena: std.mem.Allocator) ![]const u8 {
    _ = arena;
    return ask.question;
}

pub fn run(ask: Ask, context: Context, user: anytype) ![]const u8 {
    return user.ask(context.arena, ask.question);
}
