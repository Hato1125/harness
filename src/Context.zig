const std = @import("std");

const tool = @import("tool.zig");

io: std.Io,
arena: std.mem.Allocator,
client: *std.http.Client,
env: *const std.process.Environ.Map,
tools: tool.Config,
