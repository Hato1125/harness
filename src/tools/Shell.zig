const std = @import("std");

const Context = @import("../Context.zig");
const llm = @import("../llm.zig");
const tool = @import("../tool.zig");
const Shell = @This();

const timeout_seconds = "120";
const timeout_exit_code = 124;
const max_output_bytes = 1024 * 1024;

pub const definition: llm.Tool = .{
    .name = "shell",
    .description = "Run a shell command in the current directory and return " ++
        "its output and exit status. The command runs in a sandbox: only " ++
        "the current directory is writable, .git is read-only, and there " ++
        "is no network. It is stopped after " ++ timeout_seconds ++ " seconds.",
    .parameters =
    \\{"type":"object","properties":{"command":{"type":"string"}},
    \\ "required":["command"]}
    ,
};

pub const needs_approval = true;

command: []const u8,

pub fn summary(self: Shell, arena: std.mem.Allocator) ![]const u8 {
    _ = arena;

    return self.command;
}

pub fn run(self: Shell, context: Context, user: anytype) ![]const u8 {
    _ = user;

    const arena = context.arena;
    const join = std.Io.Dir.path.join;

    const home = context.env.get("HOME") orelse return error.HomeNotSet;
    const path = context.env.get("PATH") orelse return error.PathNotSet;
    const project = try std.process.currentPathAlloc(context.io, arena);

    // The project is writable in the sandbox, so it must not hold the home.
    if (contains(project, home)) return error.ProjectContainsHome;

    const cache = context.env.get("XDG_CACHE_HOME") orelse
        try join(arena, &.{ home, ".cache" });
    const sandbox_home = try join(arena, &.{
        cache,
        "harness",
        "home",
    });
    const git = try join(arena, &.{ project, ".git" });

    try std.Io.Dir.cwd().createDirPath(context.io, sandbox_home);

    const result = try std.process.run(arena, context.io, .{
        .argv = &.{
            "bwrap",
            "--ro-bind",
            "/",
            "/",
            "--dev",
            "/dev",
            "--proc",
            "/proc",
            "--tmpfs",
            "/tmp",
            // /run holds the D-Bus and agent sockets, which reach outside
            // the sandbox.
            "--tmpfs",
            "/run",
            "--bind",
            sandbox_home,
            home,
            "--bind",
            project,
            project,
            "--ro-bind-try",
            git,
            git,
            "--chdir",
            project,
            "--unshare-all",
            "--die-with-parent",
            // Without a new session, the command could type into the
            // terminal that runs the harness.
            "--new-session",
            "--clearenv",
            "--setenv",
            "PATH",
            path,
            "--setenv",
            "HOME",
            home,
            "--",
            "timeout",
            "--kill-after=5",
            timeout_seconds,
            "sh",
            "-c",
            self.command,
        },
        .stdout_limit = .limited(max_output_bytes),
        .stderr_limit = .limited(max_output_bytes),
    });

    const output = try std.mem.concat(arena, u8, &.{
        result.stdout,
        result.stderr,
    });

    return report(
        arena,
        try clip(arena, output, tool.max_result_bytes),
        result.term,
    );
}

fn contains(dir: []const u8, path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, dir)) return false;

    return path.len == dir.len or
        dir[dir.len - 1] == '/' or
        path[dir.len] == '/';
}

fn clip(
    arena: std.mem.Allocator,
    output: []const u8,
    max_bytes: usize,
) ![]const u8 {
    if (output.len <= max_bytes) return output;

    // Errors tend to come last, so the end is kept as well as the start.
    const head = tool.headLines(output, max_bytes / 2);
    const tail = tool.tailLines(output, max_bytes / 2);

    return arena.print("{s}\n[... {d} bytes omitted ...]\n{s}", .{
        head,
        output.len - head.len - tail.len,
        tail,
    });
}

fn report(
    arena: std.mem.Allocator,
    output: []const u8,
    term: std.process.Child.Term,
) ![]const u8 {
    const ended = output.len == 0 or std.mem.endsWith(u8, output, "\n");
    const separator = if (ended) "" else "\n";

    if (term == .exited and term.exited == timeout_exit_code) {
        return arena.print("{s}{s}[timed out after {s} seconds]", .{
            output,
            separator,
            timeout_seconds,
        });
    }

    return arena.print("{s}{s}[{f}]", .{
        output,
        separator,
        term,
    });
}

const testing = std.testing;

test "contains compares whole path components" {
    try testing.expect(contains("/home/user", "/home/user"));
    try testing.expect(contains("/home", "/home/user"));
    try testing.expect(contains("/", "/home/user"));
    try testing.expect(!contains("/home/us", "/home/user"));
    try testing.expect(!contains("/home/user/project", "/home/user"));
}

test "clip keeps the start and the end" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectEqualStrings("a\nb\n", try clip(arena, "a\nb\n", 10));
    try testing.expectEqualStrings(
        "aaa\n\n[... 8 bytes omitted ...]\nddd\n",
        try clip(arena, "aaa\nbbb\nccc\nddd\n", 10),
    );
}

test "report appends how the command ended" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectEqualStrings(
        "[exited with code 0]",
        try report(arena, "", .{ .exited = 0 }),
    );
    try testing.expectEqualStrings(
        "oops\n[exited with code 1]",
        try report(arena, "oops", .{ .exited = 1 }),
    );
    try testing.expectEqualStrings(
        "slow\n[timed out after 120 seconds]",
        try report(arena, "slow\n", .{ .exited = timeout_exit_code }),
    );
}
