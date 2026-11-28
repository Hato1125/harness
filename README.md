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
| `edit` | Replaces one part of an existing file. Fails unless the old text matches exactly one place. |
| `ask` | Asks the user a question and returns the answer. |
| `list` | Lists the entries of a directory, including hidden ones. |
| `diff` | Compares two files and returns a unified diff. |
| `find` | Recursively finds files whose names match a glob pattern. |
| `grep` | Searches file contents for a regular expression with `rg` (ripgrep). |
| `shell` | Runs a shell command in a `bwrap` (bubblewrap) sandbox. |
| `fetch` | Fetches a web page and returns its text. |
| `search` | Searches the web through a SearXNG instance. |

Tool results over 16 KiB are cut and end with a notice. `read` reports the lines it
returned, so the rest can be read with `offset` and `limit`.

In the `shell` sandbox, only the current directory is writable, `.git` is read-only, the
home directory is replaced by `~/.cache/harness/home`, and there is no network. A command
is stopped after 120 seconds.

`search` asks a SearXNG instance, which must have the `json` format enabled in its
settings. Its address is `tools.search.url` in the `Harness` config, then the `SEARXNG_URL`
environment variable, then `http://127.0.0.1:8888`.

```zig
.tools = .{ .search = .{
    .url = "http://192.168.1.7:8888",
} },
```
