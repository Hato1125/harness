const std = @import("std");
const Harness = @import("Harness.zig");

pub fn main(init: std.process.Init) !void {
    try (Harness{
        .process = init,
        .provider = .{ .llama = .{} },
    }).start();
}
