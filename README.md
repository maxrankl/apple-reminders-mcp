# Reminders MCP

A local [Model Context Protocol](https://modelcontextprotocol.io) server for **Apple Reminders on macOS**, with a small settings app. It lets an MCP client such as Claude read and edit the reminder lists you choose, and nothing else.

- **Local only.** It makes no network connections, opens no ports, sends no telemetry and uses no cloud service. MCP clients talk to it over stdin/stdout. Inside the Mac, the bridge reaches the background service through launchd/XPC (local IPC).
- **Public APIs only.** EventKit for reminders, ServiceManagement for the background service, SwiftUI for the window. No AppleScript, no `osascript`, no private frameworks, and it never reads the Reminders database files.
- **You choose the lists.** No list is visible until you select one in the app.

> **What "local" does and doesn't cover:** whatever a tool returns (for example a reminder's title and notes) goes to the MCP client, and Claude sends it to its model in the cloud to answer you. The list selection is how you control what can ever be shared. Reminders' own iCloud sync is unaffected.

## How it works

```
Claude Desktop ──stdin/stdout──▶ reminders-mcp --stdio            (bridge, started by Claude)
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
| Settings window | You (double-click the app) | Grant access, choose lists, set read-only/delete, connect Claude, run the self-test |
| `--stdio` bridge | The MCP client (e.g. Claude) | Speaks MCP. Touches no reminders itself, only forwards calls |
| `--agent` service | launchd, when the bridge connects | Owns the Reminders permission and enforces your settings. Exits after 2 idle minutes |

**Why a background service?** macOS grants Reminders access to the *responsible process*. A server that Claude Desktop starts directly counts as Claude, and Claude Desktop is reported to have no Reminders usage description, so macOS denies access silently ([anthropics/claude-code#63032](https://github.com/anthropics/claude-code/issues/63032), [#83428](https://github.com/anthropics/claude-code/issues/83428)). The background service is started by launchd from this app's bundle, so macOS asks about **Reminders MCP** and the permission belongs to this app, whoever the MCP client is.

## Install (no Terminal needed)

Requires macOS 13 or later. It's developed for macOS 27, and CI builds on macOS 15.

1. Download `Reminders-MCP.zip` from the latest GitHub **Release** (or, for an untagged build, from the **Actions** run's artifacts) and unzip it.
2. Move **Reminders MCP.app** to **Applications**, then open it.
   The app is not notarized, so macOS blocks the first launch. Open **System Settings > Privacy & Security**, scroll to the message about Reminders MCP and click **Open Anyway**.
3. In the app:
   1. **Reminders access → Grant access…** and allow full access.
   2. **Lists MCP clients may access**: tick the lists Claude may use (for example *Masterarbeit*).
   3. Optional: **Read-only**, or **Allow deleting reminders**.
   4. **Background service → Allow MCP clients to connect.** macOS may ask you to allow it in **System Settings > General > Login Items & Extensions**. Then click **Test connection**.
   5. **Claude Desktop → Add to Claude Desktop.** This adds the server to `claude_desktop_config.json` (after making a backup copy next to it).
4. Quit Claude completely (⌘Q) and reopen it.

Changes to lists, read-only and delete take effect on the next tool call. You don't need to restart Claude for them.

## Configuration

### In the app (recommended)

| Setting | Default | Effect |
|---------|---------|--------|
| Only allow the selected lists | **on, nothing selected** | Lists that aren't selected are invisible to every tool |
| Read-only | off | All write tools return a `read_only` error |
| Allow deleting reminders | off | `delete_reminder` returns `delete_disabled` unless on |
| Allow MCP clients to connect | off | Registers/unregisters the on-demand background service |

### Environment variables (optional, in the MCP client's config)

These can only **narrow** what the app allows:

| Variable | Effect |
|----------|--------|
| `REMINDERS_MCP_LISTS=Masterarbeit,Uni` | Only lists with these exact titles (comma-separated). If set but empty, **no** list is accessible |
| `REMINDERS_MCP_READONLY=1` | Read-only, whatever the app says. Unrecognised values count as `1` |
| `REMINDERS_MCP_ALLOW_DELETE=0` | Forces delete off even if the app enables it. (`=1` only matters in direct mode without the app; it never overrides the app's setting) |
| `REMINDERS_MCP_DIRECT=1` | Skip the background service and use EventKit inside the `--stdio` process (see *Permissions*) |

**Combination rule:** a list must pass both the app's selection and `REMINDERS_MCP_LISTS`. Read-only applies if either source sets it. Delete must be enabled in the app and not disabled with `=0`, and is always off in read-only mode. The environment can never grant more than the app allows.

### Claude Desktop `claude_desktop_config.json`

The app writes this for you. To add it by hand, open Claude › Settings › Developer › Edit Config:

```json
{
  "mcpServers": {
    "apple-reminders": {
      "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
      "args": ["--stdio"],
      "env": {
        "REMINDERS_MCP_LISTS": "Masterarbeit"
      }
    }
  }
}
```

The `env` block is optional. Here it additionally limits the server to the list *Masterarbeit*, on top of the app's selection.

## Tools

Every tool takes a JSON object that is validated against a strict JSON Schema (`additionalProperties: false`, typed, with ranges). Each one returns JSON as text content and as `structuredContent`. Errors come back as `isError: true` with `{"error": {"code": …, "message": …}}`.

| Tool | Input | Output |
|------|-------|--------|
| `list_lists` | – | `{lists: [{id, title, source: {title, type}, allows_modifications, open_count, completed_count}], allowlist_active}` |
| `list_reminders` | `list?` (title or id), `status?` `open`\|`completed`\|`all` (default `open`), `due_before?`, `due_after?`, `search?`, `limit?` (1–1000, default 200) | `{count, truncated, reminders: [Reminder]}` |
| `get_reminder` | `id` | `{reminder: Reminder}` |
| `create_reminder` | `list`, `title`, `notes?`, `due?`, `priority?` (0–9), `url?` | `{reminder: Reminder}` (re-read after saving) |
| `update_reminder` | `id`, `title?`, `notes?` (null clears), `due?` (null clears), `priority?`, `url?` (null clears), `list?` (moves it) | `{reminder: Reminder}` |
| `set_completed` | `id`, `completed` (bool) | `{reminder: Reminder}` |
| `delete_reminder` | `id`, `confirm_title` (must equal the title exactly) | `{deleted: true, id, title}` |

**Reminder:** `id`, `external_id`, `list {id, title}`, `title`, `notes`, `due`, `due_type` (`"date"` \| `"date_time"` \| null), `priority`, `priority_label` (`none`/`high`/`medium`/`low`), `completed`, `completion_date`, `url`, `creation_date`, `modification_date`, `has_alarms`, `recurrence` (summary such as `"every 2 weeks on Mon, Wed"`). Every key is always present, with `null` where there's no value.

**Dates.** Input is ISO 8601:
- `2026-12-24` sets a due date without a time. It's stored as date-only `dueDateComponents` (no hour or minute), so Reminders shows it as a day.
- `2026-12-24T18:30`, `…T18:30:00+01:00` or `…Z` sets a due date with a time. Without an offset, the time is taken in the Mac's time zone.

Output uses the Mac's time zone with an explicit offset (`2026-12-24T18:30:00+01:00`, never `Z`). Date-only values are output as `YYYY-MM-DD`. For filtering, `due_after` is inclusive and `due_before` is exclusive. A date-only value counts as 00:00 local time, and reminders without a due date are excluded when a due filter is set.

**Priorities** follow EventKit's scale: 0 none, 1 high, 5 medium, 9 low (1–4 count as high, 6–9 as low).

### IDs and iCloud sync

- `id` is `calendarItemIdentifier`, a local id on this Mac. Apple: *"A full sync with the calendar will lose this identifier."* After an iCloud reset or a full re-sync, old ids return `not_found`. Call `list_reminders` again to get the current ones.
- `external_id` is `calendarItemExternalIdentifier`, the server's id, which is shared across devices. Apple notes that duplicates are possible (for example an item imported into several lists), and that for Exchange accounts it differs between devices for reminders. Every tool accepts it as a fallback for `id`. If it matches more than one reminder, the tool asks for `id`.
- Lists are identified by `calendarIdentifier`, which can also change after a full sync. If that happens, re-select the list in the app.

## Permissions: who macOS asks

| How the server runs | macOS attributes Reminders access to | Notes |
|---------------------|--------------------------------------|-------|
| **Default:** bridge started by Claude Desktop → background service | **Reminders MCP** (the background service runs from the app bundle under launchd) | Granted once in the app. Works for any MCP client |
| `--stdio` with `REMINDERS_MCP_DIRECT=1`, started by **Claude Desktop** | **Claude** | Reported to be denied without a prompt (see links above) |
| Any mode started from **Terminal**/iTerm (incl. Claude Code in a terminal) | **the terminal app** | `--authorize` from Terminal grants the *terminal*, not Claude |

The binary also embeds `Support/Info.plist` in its `__TEXT,__info_plist` section, using `-sectcreate` via `linkerSettings` in `Package.swift`. That way a standalone copy has the usage descriptions too.

**Ad-hoc signing:** release builds are ad-hoc signed unless you build with your own Developer ID. macOS ties the Reminders permission and the background-service approval to the exact build, so after an update it may ask you again. Re-grant access in the app.

## Feature gaps (public EventKit API)

| Feature | Supported? |
|---------|-----------|
| List sections / groups | ✗ No public API |
| Tags | ✗ No public API |
| Subtasks | ✗ No public API |
| Flagged | ✗ No public API |
| Time and relative alarms | ✓ `EKAlarm(absoluteDate:)`, `EKAlarm(relativeOffset:)` (only reported as `has_alarms`) |
| Location alarms | ✓ `EKAlarm.structuredLocation` + `proximity` (only reported as `has_alarms`) |
| "Early reminder" | No dedicated API; closest is a relative alarm |

These were verified in Apple's EventKit documentation (see [docs/ASSUMPTIONS.md](docs/ASSUMPTIONS.md)). To test them on your Mac, use **Check EventKit features** in the app. Unsupported features are not emulated through private APIs or the database.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `access_denied` | Open the app and grant access, or allow **Reminders MCP** in **System Settings > Privacy & Security > Reminders**. If you use `REMINDERS_MCP_DIRECT=1`, the app that launches the server needs the permission instead (see the table above) |
| "background service could not be reached" | The error names the cause and the service state. In the app: turn on **Allow MCP clients to connect**, approve **Reminders MCP** in **System Settings > General > Login Items & Extensions**, click **Re-register background service** (this fixes a registration that points to an older copy or location of the app), then **Test connection**. If it still fails, click **Collect diagnostics** › **Copy output** and include the text in a bug report |
| Claude doesn't show the tools | Check that the app says *Configured* under Claude Desktop, then quit Claude with ⌘Q and reopen it. Claude's MCP log is in `~/Library/Logs/Claude/` |
| A list is missing | It isn't selected in the app, or it's excluded by `REMINDERS_MCP_LISTS` |
| `not_found` for an id that worked before | The local id changed after a full sync. List the reminders again |
| Everything stopped working after an update | Re-grant Reminders access and re-approve the background service (see *Ad-hoc signing*) |
| Where are the logs? | `~/Library/Logs/Reminders MCP/reminders-mcp.log` (app, bridge and background service; never reminder contents beyond error messages). **Collect diagnostics** shows the last lines |
| You want to start over | Remove **Reminders MCP** in Privacy & Security > Reminders and in Login Items, then open the app again |

## Manual verification checklist

1. The app shows **Full access granted** and your selected lists.
2. **Test connection** reports the background service's version.
3. **Run self-test** passes. It creates the temporary list `MCP-Test`, runs create → update → search → complete → reopen → delete plus the safety checks, and removes the list again. Your other lists are never touched, because the test runs with an allowlist containing only `MCP-Test`.
4. Connect with the [MCP Inspector](https://github.com/modelcontextprotocol/inspector). Command: `/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp`, arguments: `--stdio`. Call every tool once:
   `list_lists` → `list_reminders` → `create_reminder` (in an allowed list) → `get_reminder` → `update_reminder` (with `"due": null`) → `set_completed` → `delete_reminder` (with delete enabled in the app).
5. Check the safety settings: with **Read-only** on, `create_reminder` fails with `read_only`. A list you haven't selected doesn't appear in `list_lists`.
6. Create or complete a reminder through Claude and confirm that the change appears on your iPhone via iCloud.
7. Edit a reminder on your iPhone and confirm that `list_reminders` shows the change. Every call refreshes sources.

## Building from source

Developers can build from source. This needs Xcode 16 or later, or its command line tools.

```sh
swift build                 # debug build
swift test                  # unit tests (also run on Linux)
scripts/build-app.sh        # build/Reminders MCP.app + build/Reminders-MCP.zip (universal, ad-hoc signed)
SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh   # signed for distribution
```

To use it only from the command line, without the app, build with `swift build -c release`, copy `.build/release/reminders-mcp` to `~/.local/bin/reminders-mcp`, and run it with `REMINDERS_MCP_DIRECT=1`. In that mode the terminal (or whatever launches it) needs Reminders access, which you can trigger once with `reminders-mcp --authorize`. Other CLI modes: `--self-test`, `--feature-probe`, and `--demo`, which serves MCP with built-in sample data and never touches Reminders.

### Project layout

| Module | Platform | Contents |
|--------|----------|----------|
| `RemindersCore` | macOS + Linux | Configuration, safety policy, ISO 8601 dates, JSON shapes, tool schemas, tool service, self-test, Claude config editing |
| `RemindersEventKit` | macOS | The only EventKit code: `EventKitReminderStore`, test-list management, feature probe |
| `RemindersMCP` | macOS + Linux | MCP layer: official [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) 0.12.1 over stdio |
| `RemindersAgent` | macOS | XPC interface, background-service listener, bridge client |
| `RemindersApp` | macOS | SwiftUI settings window |
| `reminders-mcp` | – | The single executable that selects the role |

Tests (`Tests/RemindersCoreTests`, swift-testing) cover date parsing, the allowlist, read-only and delete enforcement, JSON shapes and schemas, Claude config editing, and the full self-test against an in-memory store. CI runs them on Linux and macOS, smoke-tests the MCP protocol over stdio, and builds the app bundle.

## Compatibility

- **macOS:** 13 or later. Reminders access uses `requestFullAccessToReminders` on macOS 14+ and falls back to `requestAccess(to: .reminder)` on 13.
- **MCP:** the server implements protocol revisions 2024-11-05 through 2025-11-25, using the `initialize` handshake. Under the 2026-07-28 spec, clients that support both versions fall back to the handshake for such servers. Once SDK 1.0 is final, upgrading it will also serve modern clients that never send `initialize`.
- **Tools:** the tool names and JSON shapes above are the public interface. Future versions should only add fields.
