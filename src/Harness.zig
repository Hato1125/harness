const std = @import("std");
const Io = std.Io;
const Context = @import("Context.zig");
const Approval = @import("provider.zig").Approval;
const Event = @import("provider.zig").Event;
const Message = @import("provider.zig").Message;
const Provider = @import("provider.zig").Provider;
const ProviderConfig = @import("provider.zig").Config;
const tool = @import("tool.zig");
const Harness = @This();

const max_tool_rounds = 32;

// A terminal wraps pasted text in these markers while bracketed paste is on.
const paste_mode_on = "\x1b[?2004h";
const paste_mode_off = "\x1b[?2004l";
const paste_start = "\x1b[200~";
const paste_end = "\x1b[201~";

const system_prompt =
    \\Paths in tool arguments are relative to the current working directory.
;

// An error name alone reads as a fault, and the model then looks for another
// way to do the same thing.
const declined =
    \\The user declined this action. Do not retry it, and do not try another
    \\way to get the same result. Stop and ask the user how to proceed.
;

process: std.process.Init,
provider: ProviderConfig,
tools: tool.Config = .{},

pub fn start(harness: Harness) !void {
    const process = harness.process;
    const arena = process.arena.allocator();

    var out_buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writer(process.io, &out_buffer);

    var in_buffer: [64 * 1024]u8 = undefined;
    var stdin = Io.File.stdin().reader(process.io, &in_buffer);

    var client: std.http.Client = .{
        .allocator = process.gpa,
        .io = process.io,
    };
    defer client.deinit();

    const context: Context = .{
        .io = process.io,
        .arena = arena,
        .client = &client,
        .env = process.environ_map,
        .tools = harness.tools,
    };

    const terminal: Terminal = .{
        .out = &stdout.interface,
        .in = &stdin.interface,
        .arena = arena,
    };

    var provider = try Provider.init(
        harness.provider,
        arena,
        process.environ_map,
    );
    defer provider.stop(context);

    provider.connect(context) catch |err| {
        if (err != error.ServerUnreachable) return terminal.report(err);
        terminal.print("error: cannot reach {s} at {s}\n", .{
            provider.name(),
            provider.url() orelse "?",
        });
        return;
    };

    const interactive = try Io.File.stdin().isTty(process.io);
    if (interactive) terminal.print(paste_mode_on, .{});
    defer if (interactive) terminal.print(paste_mode_off, .{});

    try chat(context, terminal, &provider);
}

fn chat(context: Context, terminal: Terminal, provider: *Provider) !void {
    const arena = context.arena;

    var messages: std.ArrayList(Message) = .empty;
    try messages.append(arena, .{
        .role = .system,
        .content = system_prompt,
    });

    while (terminal.readLine("> ")) |line| {
        if (line.len == 0) continue;
        if (std.mem.eql(u8, line, "/exit")) break;

        if (std.mem.startsWith(u8, line, "/")) {
            runCommand(context, provider, line[1..]) catch |err|
                terminal.report(err);
            continue;
        }

        const owned_line = try arena.dupe(u8, line);
        try messages.append(arena, .{
            .role = .user,
            .content = owned_line,
        });

        runTurn(
            context,
            terminal,
            provider,
            &messages,
        ) catch |err| terminal.report(err);
    }
}

fn runCommand(context: Context, provider: *Provider, line: []const u8) !void {
    const separator = std.mem.indexOfScalar(u8, line, ' ') orelse line.len;
    const name = line[0..separator];
    const args = std.mem.trim(u8, line[separator..], " ");

    try provider.command(context, name, args);
}

fn runTurn(
    context: Context,
    terminal: Terminal,
    provider: *Provider,
    messages: *std.ArrayList(Message),
) !void {
    const arena = context.arena;

    for (0..max_tool_rounds) |_| {
        terminal.print("\n", .{});

        const message = try provider.complete(
            context,
            messages.items,
            &tool.definitions,
            terminal,
        );
        try messages.append(arena, message);

        if (message.content.len > 0) terminal.print("\n\n", .{});

        const tool_calls = message.tool_calls orelse return;

        for (tool_calls) |call| {
            const function = call.function;
            const result = runTool(
                context,
                terminal,
                function.name,
                function.arguments,
            ) catch |err|
                try std.fmt.allocPrint(arena, "error: {s}", .{@errorName(err)});

            try messages.append(arena, .{
                .role = .tool,
                .content = result,
                .tool_call_id = call.id,
            });
        }
    }

    terminal.print("stopped: too many tool rounds\n", .{});
}

fn runTool(
    context: Context,
    terminal: Terminal,
    name: []const u8,
    arguments_json: []const u8,
) ![]const u8 {
    const arena = context.arena;
    const call = try tool.parse(arena, name, arguments_json);

    terminal.print("[{s}] {s}\n", .{ @tagName(call), try tool.summary(arena, call) });

    if (tool.needsApproval(call) and !terminal.confirm("allow? [y/N] "))
        return declined;

    return tool.run(context, call, terminal);
}

const Terminal = struct {
    out: *Io.Writer,
    in: *Io.Reader,
    arena: std.mem.Allocator,

    pub fn onEvent(terminal: Terminal, event: Event) void {
        switch (event) {
            .thinking => terminal.print("\x1b[2mthinking...\x1b[0m\n\n", .{}),
            .text => |text| terminal.print("{s}", .{text}),
            .tool => |title| terminal.print("[{s}]\n", .{title}),
        }
    }

    pub fn ask(
        terminal: Terminal,
        arena: std.mem.Allocator,
        question: []const u8,
    ) ![]const u8 {
        _ = question;
        const answer = terminal.readLine("answer: ") orelse return error.NoAnswer;
        return arena.dupe(u8, answer);
    }

    fn report(terminal: Terminal, err: anyerror) void {
        terminal.print("error: {s}\n", .{@errorName(err)});
    }

    fn print(terminal: Terminal, comptime fmt: []const u8, args: anytype) void {
        terminal.out.print(fmt, args) catch {};
        terminal.out.flush() catch {};
    }

    fn readLine(terminal: Terminal, prompt: []const u8) ?[]const u8 {
        terminal.print("{s}", .{prompt});
        const line = terminal.in.takeDelimiter('\n') catch return null;
        const first = std.mem.trimEnd(u8, line orelse return null, "\r");
        if (std.mem.find(u8, first, paste_start) == null) return first;

        return terminal.readPaste(first) catch null;
    }

    // A line break inside a paste must not end the input, so lines are
    // joined until the terminal marks the end of the paste.
    fn readPaste(terminal: Terminal, first: []const u8) ![]const u8 {
        const arena = terminal.arena;

        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(arena, first);

        while (insidePaste(text.items)) {
            const line = try terminal.in.takeDelimiter('\n') orelse break;
            try text.append(arena, '\n');
            try text.appendSlice(arena, line);
        }

        const opened = try std.mem.replaceOwned(
            u8,
            arena,
            text.items,
            paste_start,
            "",
        );

        return std.mem.replaceOwned(u8, arena, opened, paste_end, "");
    }

    fn insidePaste(text: []const u8) bool {
        const opened = std.mem.findLast(u8, text, paste_start) orelse
            return false;
        const closed = std.mem.findLast(u8, text, paste_end) orelse
            return true;

        return opened > closed;
    }

    pub fn approve(terminal: Terminal, approval: Approval) bool {
        terminal.print("[{s}] ", .{approval.title});
        return terminal.confirm("allow? [y/N] ");
    }

    fn confirm(terminal: Terminal, question: []const u8) bool {
        terminal.discardTypedAhead();

        const answer = terminal.readLine(question) orelse return false;
        return std.mem.eql(u8, std.mem.trim(u8, answer, " "), "y");
    }

    // Input typed before a question is shown, such as the rest of a paste,
    // must not answer it.
    fn discardTypedAhead(terminal: Terminal) void {
        const stdin = std.posix.STDIN_FILENO;

        // Input from a pipe or a file is kept, so scripted answers still work.
        const attributes = std.posix.tcgetattr(stdin) catch return;

        // std has no tcflush. Setting the same attributes with FLUSH drops
        // the pending input as well.
        std.posix.tcsetattr(stdin, .FLUSH, attributes) catch return;
        terminal.in.tossBuffered();
    }
};
