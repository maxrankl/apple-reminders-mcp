# Connecting MCP clients

Every client starts the same server: the app's executable with the argument `--stdio`.

```
Command:   /Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp
Arguments: --stdio
Transport: stdio
```

Before connecting a client, open **Reminders MCP.app**, grant Reminders access, tick the lists you want to share, and turn on **Allow MCP clients to connect** (see the [README](../README.md#install)).

The easiest way is the app's **Connect an MCP client** section: pick your client and click **Add to …**. For clients that use a config file, the app changes only its own `apple-reminders` entry, keeps everything else (including an `env` block you added by hand), and saves a backup copy next to the file first. It refuses to touch files it can't parse, such as JSON with comments.

You can print the snippets below for your own install location with:

```sh
"/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp" --client-config <client>
```

Client config locations and formats were checked against each client's documentation on 2026-12-12. Clients change quickly; if something here is out of date, please [open an issue](../../../issues/new/choose).

---

## Claude Desktop

The app writes `~/Library/Application Support/Claude/claude_desktop_config.json`. By hand: **Claude › Settings › Developer › Edit Config**, then add:

```json
{
  "mcpServers": {
    "apple-reminders": {
      "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
      "args": ["--stdio"]
    }
  }
}
```

Quit Claude completely (⌘Q) and reopen it. Logs: `~/Library/Logs/Claude/`.

## Claude Code

Run once in Terminal (user scope, available in every project):

```sh
claude mcp add --scope user apple-reminders -- '/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp' --stdio
```

Check it with `claude mcp list` or `/mcp` inside Claude Code. Because the bridge talks to the background service, your terminal app does **not** need Reminders access.

Docs: <https://code.claude.com/docs/en/mcp>

## ChatGPT desktop and Codex

The ChatGPT desktop app, the Codex CLI and the Codex IDE extension share `~/.codex/config.toml`. The app adds this table (or run `codex mcp add apple-reminders -- '/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp' --stdio`):

```toml
[mcp_servers.apple-reminders]
command = "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp"
args = ["--stdio"]
```

Restart the app afterwards. Optional environment variables go in a sub-table:

```toml
[mcp_servers.apple-reminders.env]
REMINDERS_MCP_READONLY = "1"
```

The chat-only ChatGPT apps (web, iOS) can't start local servers.

Docs: <https://developers.openai.com/codex/mcp>

## Cursor and the Grok Build editor

The app writes `~/.cursor/mcp.json`, which applies to every project and is also read by the Grok Build CLI:

```json
{
  "mcpServers": {
    "apple-reminders": {
      "type": "stdio",
      "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
      "args": ["--stdio"]
    }
  }
}
```

Reload the MCP servers in the settings (or restart the editor) and enable the server if it's off.

Docs: <https://cursor.com/docs/mcp>

## Grok Build CLI

The app writes `~/.grok/config.toml` (or run `grok mcp add apple-reminders -- '/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp' --stdio`):

```toml
[mcp_servers.apple-reminders]
command = "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp"
args = ["--stdio"]
```

Grok Build also picks up the server from `~/.cursor/mcp.json` and `~/.claude.json`, so you only need one of them. Check it with `grok mcp list` or `grok mcp doctor apple-reminders`; server logs are in `~/.grok/logs/mcp/`.

Docs: <https://docs.x.ai/build/features/mcp-servers>

## VS Code (GitHub Copilot)

The app writes your user profile's `~/Library/Application Support/Code/User/mcp.json` (note the `servers` key), or run:

```sh
code --add-mcp '{"args":["--stdio"],"command":"/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp","name":"apple-reminders","type":"stdio"}'
```

```json
{
  "servers": {
    "apple-reminders": {
      "type": "stdio",
      "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
      "args": ["--stdio"]
    }
  }
}
```

Start the server from the **MCP: List Servers** command or the tools picker in Copilot Chat (agent mode). If your `mcp.json` contains comments, the app leaves it alone: use **MCP: Open User Configuration** and paste the entry.

Docs: <https://code.visualstudio.com/docs/copilot/customization/mcp-servers>

## LM Studio

The app writes `~/.lmstudio/mcp.json`. By hand: **Program** tab in the right sidebar › **Install › Edit mcp.json**:

```json
{
  "mcpServers": {
    "apple-reminders": {
      "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
      "args": ["--stdio"]
    }
  }
}
```

Use a model with tool-use support. LM Studio asks before each tool call unless you allow it.

Docs: <https://lmstudio.ai/docs/app/mcp>

## Gemini CLI

The app adds the server to `~/.gemini/settings.json`:

```json
{
  "mcpServers": {
    "apple-reminders": {
      "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
      "args": ["--stdio"]
    }
  }
}
```

Check it with `/mcp` inside Gemini CLI.

Docs: <https://github.com/google-gemini/gemini-cli/blob/main/docs/tools/mcp-server.md>

## Ollama and other local models

Ollama runs models but has no MCP client of its own, so you need an MCP host in between. The app writes `~/.mcphost.json` for [MCPHost](https://github.com/mark3labs/mcphost):

```json
{
  "mcpServers": {
    "apple-reminders": {
      "type": "local",
      "command": ["/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp", "--stdio"]
    }
  }
}
```

Then run it with a tool-capable model, for example:

```sh
mcphost --model ollama:qwen3
```

Other hosts work the same way: [ollmcp (mcp-client-for-ollama)](https://github.com/jonigl/mcp-client-for-ollama) accepts the Claude Desktop JSON above, and LM Studio (above) runs local models directly. Small models are less reliable with tools; prefer a model that is trained for tool use.

## Any other MCP client

Use the command and argument at the top of this page with the **stdio** transport. Most clients accept the Claude Desktop JSON format. Optional `env` variables can restrict access further (see [CONFIGURATION.md](CONFIGURATION.md#environment-variables-optional-in-the-clients-config)).

To try the tools without a client, use the [MCP Inspector](https://github.com/modelcontextprotocol/inspector):

```sh
npx @modelcontextprotocol/inspector "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp" --stdio
```

## Remote and web clients

Reminders MCP is a local stdio server on purpose: it opens no network port. Web-only clients (claude.ai in a browser, ChatGPT web) can't reach it. Use their desktop apps instead.
