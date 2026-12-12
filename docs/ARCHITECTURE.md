# How it works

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

**IDs and iCloud.** Reminder `id`s are local to the Mac and can change after a full iCloud re-sync; if an id stops working, list the reminders again. Every tool also accepts the cross-device `external_id`. Details in [TOOLS.md](TOOLS.md).

## Project layout

| Module | Platform | Contents |
|--------|----------|----------|
| `RemindersCore` | macOS + Linux | Configuration, safety policy, dates, JSON shapes, tool schemas, tool service, self-test, client config editing |
| `RemindersEventKit` | macOS | The only EventKit code |
| `RemindersMCP` | macOS + Linux | MCP layer on the official [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) over stdio |
| `RemindersAgent` | macOS | XPC interface, background service, bridge client |
| `RemindersApp` | macOS | SwiftUI settings window |
| `reminders-mcp` | – | The single executable that selects the role |

Design decisions and how they were verified are in [ASSUMPTIONS.md](ASSUMPTIONS.md).

## Compatibility

- **macOS 13 or later**, Apple silicon and Intel. Uses `requestFullAccessToReminders` on macOS 14+ and falls back to `requestAccess(to: .reminder)` on 13.
- **MCP protocol revisions 2024-11-05 through 2025-11-25** (official Swift SDK 0.12.1). Clients on the 2026-07-28 spec that also support older servers fall back to the `initialize` handshake automatically.
- The tool names and JSON shapes are the public interface; future versions only add fields.
