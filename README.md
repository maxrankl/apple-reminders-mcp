# Reminders MCP

**Let AI assistants read and manage your Apple Reminders, on your Mac, with your rules.**

Reminders MCP is a local [Model Context Protocol](https://modelcontextprotocol.io) server for Apple Reminders on macOS, with a small settings app. It works with Claude Desktop, Claude Code, ChatGPT desktop / Codex, Cursor, Grok Build, VS Code (GitHub Copilot), LM Studio, Gemini CLI, Ollama (through MCPHost) and any other MCP client that can start a local server.

<!-- Screenshot placeholder: add docs/images/settings.png (the settings window) and uncomment.
<p align="center"><img src="docs/images/settings.png" width="620" alt="The Reminders MCP settings window"></p>
-->

- **You choose the lists.** Nothing is visible until you tick a list in the app. You can also make it read-only, and deleting is off unless you turn it on.
- **Local only.** No network connections, no open ports, no telemetry, no cloud service of its own. Clients talk to it over stdin/stdout.
- **Works with any client.** macOS asks *once* for Reminders access for this app, whichever MCP client you use.
- **Public Apple APIs only.** EventKit, ServiceManagement and SwiftUI. No AppleScript, no private frameworks, and it never reads the Reminders database files.
- **Free and open source**, a single universal app for Apple silicon and Intel Macs running macOS 13 or later.

> **What "local" does and doesn't cover:** whatever a tool returns (for example a reminder's title and notes) goes to your MCP client, and most clients send it to their AI model in the cloud to answer you. The list selection is how you control what can ever be shared. Reminders' own iCloud sync is unaffected. See [SECURITY.md](SECURITY.md) for the full picture, including prompt injection through shared lists.

## Contents

- [Install](#install)
- [Connect your AI app](#connect-your-ai-app)
- [What it can do](#what-it-can-do)
- [Settings](#settings)
- [How it works](#how-it-works)
- [Troubleshooting](#troubleshooting)
- [Building from source](#building-from-source)
- [Contributing, security and license](#contributing-security-and-license)

## Install

1. Download **Reminders-MCP.zip** from the [latest release](../../releases/latest) and unzip it.
2. Move **Reminders MCP.app** to your **Applications** folder and open it.
3. The app is open source but not notarized by Apple (that needs a paid developer account), so macOS blocks the first launch. Open **System Settings › Privacy & Security**, scroll down to the message about *Reminders MCP* and click **Open Anyway**. You only need to do this once per version.
4. In the app:
   1. **Reminders access › Grant access…** and allow full access.
   2. **Lists MCP clients may access:** tick the lists your assistant may use.
   3. Optional: turn on **Read-only**, or **Allow deleting reminders**.
   4. **Background service › Allow MCP clients to connect.** macOS may ask you to approve it under **System Settings › General › Login Items & Extensions**. Then click **Test connection**.
   5. **Connect an MCP client:** pick your app and click **Add to …** (or copy the Terminal command it shows). See below.
5. Restart your AI app.

To check the download, compare it with the `Reminders-MCP.zip.sha256` file attached to the release: `shasum -a 256 -c Reminders-MCP.zip.sha256`.

## Connect your AI app

The settings app can set up these clients for you. For clients with a config file it adds only its own entry and saves a backup copy of the file first. For the others it gives you a ready-to-paste command.

| Client | How the app sets it up |
|--------|------------------------|
| Claude Desktop | Writes `claude_desktop_config.json`. Quit Claude with ⌘Q and reopen it |
| Claude Code | Copy the `claude mcp add` command and run it once in Terminal |
| ChatGPT desktop / Codex | Writes `~/.codex/config.toml` (shared by the ChatGPT desktop app, Codex CLI and IDE extension) |
| Cursor / Grok Build editor | Writes `~/.cursor/mcp.json` (the Grok Build CLI reads it too) |
| Grok Build CLI | Writes `~/.grok/config.toml`, or copy the `grok mcp add` command |
| VS Code (GitHub Copilot) | Writes your user `mcp.json`, or copy the `code --add-mcp` command |
| LM Studio | Writes `~/.lmstudio/mcp.json` |
| Gemini CLI | Writes `~/.gemini/settings.json` |
| Ollama | Ollama has no MCP client of its own; the app writes `~/.mcphost.json` for [MCPHost](https://github.com/mark3labs/mcphost) |
| Anything else | Command `/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp`, argument `--stdio` |

Step-by-step instructions and the exact snippets for every client are in **[docs/CLIENTS.md](docs/CLIENTS.md)**. You can also print them from Terminal:

```sh
"/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp" --client-config            # list clients
"/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp" --client-config cursor     # one client
```

For example, Claude Desktop's entry looks like this:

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

Then just ask, for example: *"What's due this week in my Work list?"*, *"Remind me to call the dentist tomorrow at 9"*, or *"Mark 'Buy milk' as done."*

## What it can do

| Tool | What it does | Changes data? |
|------|--------------|---------------|
| `list_lists` | Lists the lists you allowed, with open/completed counts | No |
| `list_reminders` | Lists reminders, filtered by list, status (`open`/`completed`/`all`), due range and text search | No |
| `get_reminder` | Returns one reminder with all fields | No |
| `create_reminder` | Creates a reminder with title, notes, due date or time, priority and URL | Yes |
| `update_reminder` | Changes any of those fields, clears them with `null`, or moves the reminder to another list | Yes |
| `set_completed` | Marks a reminder as done or open again | Yes |
| `delete_reminder` | Deletes a reminder; off by default, and needs the exact title as confirmation | Yes, permanently |

Every tool carries MCP annotations (`readOnlyHint`, `destructiveHint`, `idempotentHint`), which clients can use to decide when to ask you for approval. Inputs are checked against strict JSON Schemas, results come back as JSON text and as `structuredContent`, and errors come back as `isError: true` with `{"error": {"code": …, "message": …}}`. The full reference, including the reminder fields, date rules and error codes, is in [docs/TOOLS.md](docs/TOOLS.md).

**Not available through Apple's public API:** list sections and groups, tags, subtasks and flags. Alarms and recurrence exist in EventKit but this server doesn't set them yet (it reports `has_alarms` and a `recurrence` summary). Use **Check EventKit features** in the app to see what your Mac supports.

## Settings

### In the app (recommended)

| Setting | Default | Effect |
|---------|---------|--------|
| Only allow the selected lists | **on, nothing selected** | Lists that aren't selected are invisible to every tool |
| Read-only | off | All write tools return a `read_only` error |
| Allow deleting reminders | off | `delete_reminder` returns `delete_disabled` unless on |
| Allow MCP clients to connect | off | Registers the on-demand background service |

Changes take effect on the next tool call. You don't need to restart your AI app.

### Environment variables (optional, in the client's config)

These can only **narrow** what the app allows, never widen it:

| Variable | Effect |
|----------|--------|
| `REMINDERS_MCP_LISTS=Work,Errands` | Only lists with these exact titles (comma-separated). If set but empty, **no** list is accessible |
| `REMINDERS_MCP_READONLY=1` | Read-only, whatever the app says. Unrecognised values count as `1` |
| `REMINDERS_MCP_ALLOW_DELETE=0` | Forces delete off even if the app enables it. (`=1` only matters in direct mode without the app; it never overrides the app's setting) |
| `REMINDERS_MCP_DIRECT=1` | Skip the background service and use EventKit inside the `--stdio` process (see [How it works](#how-it-works)) |

This is handy to give different clients different rights, for example a read-only setup for one app:

```json
"apple-reminders": {
  "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
  "args": ["--stdio"],
  "env": { "REMINDERS_MCP_READONLY": "1", "REMINDERS_MCP_LISTS": "Work" }
}
```

## How it works

```
MCP client ──stdin/stdout──▶ reminders-mcp --stdio            (bridge, started by the client)
                                 │  local XPC (launchd Mach service, no sockets)
                                 ▼
                             reminders-mcp --agent            (background service, started on demand)
                                 │  EventKit
                                 ▼
                             Reminders (only the lists you selected)
```

All three roles are the same signed executable inside **Reminders MCP.app**:

| Role | Started by | Purpose |
|------|-----------|---------|
| Settings window | You | Grant access, choose lists and permissions, connect clients, run the self-test |
| `--stdio` bridge | The MCP client | Speaks MCP. Touches no reminders itself, only forwards calls |
| `--agent` service | launchd, when the bridge connects | Owns the Reminders permission and enforces your settings. Exits after 2 idle minutes |

**Why a background service?** macOS grants Reminders access to the *responsible process*. A server that an AI app starts directly counts as that app, and AI apps usually have no Reminders usage description, so macOS denies access without even asking ([anthropics/claude-code#63032](https://github.com/anthropics/claude-code/issues/63032)). The background service is started by launchd from this app's bundle, so macOS asks about **Reminders MCP** and the permission belongs to this app, whichever client you use.

| How the server runs | macOS asks for Reminders access for |
|---------------------|-------------------------------------|
| **Default:** client → bridge → background service | **Reminders MCP**, once, in the app |
| `REMINDERS_MCP_DIRECT=1`, started by an AI app | That AI app (usually denied silently) |
| `REMINDERS_MCP_DIRECT=1`, started from Terminal | The terminal app |

**Dates.** Inputs are ISO 8601: `2026-12-24` is a day without a time, `2026-12-24T18:30` is a time in the Mac's time zone, and an explicit offset (`+01:00`, `Z`) is honoured. Outputs always carry the Mac's offset. Priorities follow EventKit: 0 none, 1 high, 5 medium, 9 low.

**IDs and iCloud.** Reminder `id`s are local to the Mac and can change after a full iCloud re-sync; if an id stops working, list the reminders again. Every tool also accepts the cross-device `external_id`. Details in [docs/TOOLS.md](docs/TOOLS.md).

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `access_denied` | Open the app and grant access, or allow **Reminders MCP** in **System Settings › Privacy & Security › Reminders** |
| "background service could not be reached" | In the app: turn on **Allow MCP clients to connect**, approve **Reminders MCP** in **System Settings › General › Login Items & Extensions**, click **Re-register background service**, then **Test connection**. Still failing? **Collect diagnostics › Copy output** and attach it to a [bug report](../../issues/new/choose) |
| The client doesn't show the tools | Check that the app shows *Configured* for your client, then fully restart the client. Claude Desktop's log is in `~/Library/Logs/Claude/`, Grok Build's in `~/.grok/logs/mcp/` |
| "Add to …" says the file isn't plain JSON | Your config file contains comments. Use **Copy configuration** and paste the entry by hand |
| A list is missing | It isn't selected in the app, or it's excluded by `REMINDERS_MCP_LISTS` |
| `not_found` for an id that worked before | The local id changed after a full sync. List the reminders again |
| Everything stopped working after an update | Ad-hoc signed builds count as a new app after an update: re-grant Reminders access, re-approve the background service, and restart your AI app |
| Where are the logs? | `~/Library/Logs/Reminders MCP/reminders-mcp.log` (never contains reminder notes). **Collect diagnostics** shows the last lines |
| Start over | Remove **Reminders MCP** in Privacy & Security › Reminders and in Login Items, then open the app again |

### Uninstall

In the app, use **Remove from …** for each client and turn off **Allow MCP clients to connect**. Then quit it and move **Reminders MCP.app** to the Trash. Optionally remove `~/Library/Logs/Reminders MCP` and the settings with `defaults delete io.github.maxrankl.reminders-mcp`.

## Building from source

You need Xcode 16 or later (or its command line tools).

```sh
swift build                 # debug build
swift test                  # unit tests (also run on Linux)
scripts/build-app.sh        # build/Reminders MCP.app + build/Reminders-MCP.zip (universal, ad-hoc signed)
SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh   # signed with your own certificate
```

Other modes of the executable: `--self-test` (create → update → complete → delete in a temporary list), `--feature-probe`, `--authorize`, `--client-config`, and `--demo`, which serves MCP with built-in sample data and never touches Reminders. The demo also runs on Linux, which is handy for trying the protocol with the [MCP Inspector](https://github.com/modelcontextprotocol/inspector):

```sh
npx @modelcontextprotocol/inspector .build/debug/reminders-mcp --demo
```

| Module | Platform | Contents |
|--------|----------|----------|
| `RemindersCore` | macOS + Linux | Configuration, safety policy, dates, JSON shapes, tool schemas, tool service, self-test, client config editing |
| `RemindersEventKit` | macOS | The only EventKit code |
| `RemindersMCP` | macOS + Linux | MCP layer on the official [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) over stdio |
| `RemindersAgent` | macOS | XPC interface, background service, bridge client |
| `RemindersApp` | macOS | SwiftUI settings window |
| `reminders-mcp` | – | The single executable that selects the role |

Design decisions and how they were verified are in [docs/ASSUMPTIONS.md](docs/ASSUMPTIONS.md).

### Compatibility

- **macOS 13 or later**, Apple silicon and Intel. Uses `requestFullAccessToReminders` on macOS 14+ and falls back to `requestAccess(to: .reminder)` on 13.
- **MCP protocol revisions 2024-11-05 through 2025-11-25** (official Swift SDK 0.12.1). Clients on the 2026-07-28 spec that also support older servers fall back to the `initialize` handshake automatically.
- The tool names and JSON shapes are the public interface; future versions only add fields.

## Contributing, security and license

- Bug reports, client requests and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).
- Please report security problems privately as described in [SECURITY.md](SECURITY.md).
- Release history: [CHANGELOG.md](CHANGELOG.md).
- **License:** not chosen yet. <!-- TODO(maintainer): add a LICENSE file and name it here before the first public release. --> Until a license is added, the default copyright rules apply.

Reminders MCP is an independent project and is not affiliated with or endorsed by Apple, Anthropic, OpenAI, xAI, Microsoft, Google or any other company named here. Apple Reminders is a trademark of Apple Inc.
