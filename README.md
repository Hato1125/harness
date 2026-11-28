# HARNESS

HARNESS is a minimal agent harness with just the essentials. Its small footprint makes it easy to extend with the features you want when building your own harness.

It is also interface-agnostic, so you can easily add a terminal UI (TUI) or graphical UI (GUI).

## PROVIDERS

| Name | Description |
| --- | --- |
| `llama` | Connects to llama-server, or starts it with the given GGUF file. |
| `ollama` | Connects to Ollama, or starts `ollama serve`. |
| `claude` | Runs Claude Code through `claude-agent-acp` over the Agent Client Protocol. |
| `gemini` | Runs the Antigravity CLI through `agy acp` over the Agent Client Protocol. |

## BUILT-IN TOOLS

| Name | Description |
| --- | --- |
| `read` | Reads a file, or a range of its lines, and returns the contents. |
| `create` | Creates a new file with the specified content. Fails if the file already exists. |
| `write` | Replaces the entire contents of an existing file. Fails if the file does not exist. |
| `ask` | Asks the user a question and returns the answer. |
| `list` | Lists the entries of a directory, including hidden ones. |
| `diff` | Compares two files and returns a unified diff. |
| `find` | Recursively finds files whose names match a glob pattern. |

Tool results over 16 KiB are cut and end with a notice. `read` reports the lines it
returned, so the rest can be read with `offset` and `limit`.

## CONNECTION

By default, `llama` and `ollama` connect to the local server and start one if it is not
reachable. To use a server that is already running, set `url` in their `Config`, or the
`LLAMA_URL` / `OLLAMA_URL` environment variable. The `Config` value takes priority.

```zig
.{ .llama = .{
    .url = "http://192.168.1.7:8080",
} }
```

When a URL is set, no local server is started. If it is unreachable, the app prints an
error and exits.

