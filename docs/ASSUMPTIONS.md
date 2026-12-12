# Assumptions and how they were verified

Checked on 2026-12-12 against current online documentation. Re-check these when upgrading.

| # | Assumption | Verified against | Result |
|---|------------|------------------|--------|
| 1 | The official MCP Swift SDK is `modelcontextprotocol/swift-sdk`. | GitHub tags of the repository | Latest stable: **0.12.1** (2026-04-29), implements MCP revisions 2024-11-05 … **2025-11-25**. `1.0.0-rc.1` (2026-12-11) adds 2026-07-28 but is a release candidate and needs macOS 15 and Swift tools 6.2.3. **Pinned to 0.12.1.** It builds on Linux (Swift 6.2) and macOS. |
| 2 | The current MCP specification is 2026-07-28 and stdio clients still interoperate with 2025-11-25 servers. | modelcontextprotocol.io, *Versioning and Compatibility* (2026-07-28) | 2026-07-28 removes the `initialize` handshake. Its compatibility matrix says a **dual-era client** talking to a **legacy (2025-11-25) server** over stdio "Works": the client probes with `server/discover`, gets an error and falls back to `initialize`. A purely modern client would fail; switch to SDK 1.x once it is final to serve both eras. |
| 3 | `requestFullAccessToReminders` exists from macOS 14; `requestAccess(to:)` is the deprecated fallback. | Apple docs: `EKEventStore` | Confirmed. Raw `EKAuthorizationStatus` values: 0 notDetermined, 1 restricted, 2 denied, 3 fullAccess (formerly authorized), 4 writeOnly. |
| 4 | Usage strings `NSRemindersFullAccessUsageDescription` (14+) and `NSRemindersUsageDescription` (older) are required. | Apple docs: `EKEventStore` "Important" note | Confirmed; both are in `Support/Info.plist`. |
| 5 | Reminders are fetched with `predicateForReminders(in:)`, `predicateForIncompleteReminders(...)`, `predicateForCompletedReminders(...)` and the asynchronous `fetchReminders(matching:completion:)`. | Apple docs: `EKEventStore` | Confirmed. The callback is bridged with a continuation inside an actor, so nothing waits on the main thread. |
| 6 | Writes use `save(_:commit:)`, deletes `remove(_:commit:)`. | Apple docs: `EKEventStore` | Confirmed. |
| 7 | `calendarItemIdentifier` is a local id; `calendarItemExternalIdentifier` is the server id. | Apple docs for both properties | Local id: "A full sync with the calendar will lose this identifier." External id: shared across devices, but duplicates are possible and "For Exchange servers, the identifier is different between iOS and macOS and different between devices for reminders." |
| 8 | `EKEventStoreChanged` and `refreshSourcesIfNecessary()` keep data fresh. | Apple docs: `EKEventStore` | Both exist. Every call runs `refreshSourcesIfNecessary()`; after a change notification the store is `reset()`. |
| 9 | macOS attributes privacy permissions to the *responsible process*. | Public reports, e.g. anthropics/claude-code #63032, #83428, #58239 | When Claude Desktop starts an MCP server, Reminders access is attributed to Claude, whose bundle (as reported) has no Reminders usage string, so access is denied without a prompt. **This is why the server talks to a background agent inside its own app bundle.** |
| 10 | The target Mac runs macOS 27.2.1. | Stated by the user | Deployment target is macOS 13 for backward compatibility; CI builds on the macos-15 runner. Nothing macOS-27-specific is used. |

## Feature-gap check (public EventKit API)

| Feature | Public API? | Evidence |
|---------|-------------|----------|
| List sections / list groups | **No** | `EKCalendar` and `EKSource` have no group/section property. |
| Tags | **No** | No tag API on `EKReminder` or `EKCalendarItem`. |
| Subtasks | **No** | No parent/child property on `EKReminder`. |
| Flagged | **No** | No flag property on `EKReminder`. |
| Time alarms | Yes | `EKAlarm(absoluteDate:)`, `EKAlarm(relativeOffset:)` |
| Location alarms | Yes | `EKAlarm.structuredLocation` + `EKAlarm.proximity` |
| "Early reminder" | No dedicated API | Closest public equivalent: a relative alarm. |

The **Check EventKit features** button in the app (or `reminders-mcp --feature-probe`) saves a probe reminder with a time alarm, a relative alarm and a location alarm into the throwaway list `MCP-Test`, reads it back, reports what survived, and removes it again. Nothing unsupported is emulated through private APIs or the database.

## MCP client configuration (checked 2026-12-12)

| Client | Where the server is configured | Source |
|--------|--------------------------------|--------|
| Claude Desktop | `~/Library/Application Support/Claude/claude_desktop_config.json`, `mcpServers` | modelcontextprotocol.io, *Connect to local MCP servers* |
| Claude Code | `claude mcp add --scope user <name> -- <command> [args…]` | code.claude.com/docs/en/mcp |
| ChatGPT desktop / Codex | `~/.codex/config.toml`, `[mcp_servers.<name>]`; "The ChatGPT desktop app, Codex CLI, and IDE extension share this configuration." Local stdio plugins for the ChatGPT app itself are limited to approved partners | developers.openai.com/codex/mcp, developers.openai.com/plugins/deploy/desktop-only |
| Cursor / Grok Build editor | `~/.cursor/mcp.json`, `mcpServers` with `"type": "stdio"`. cursor.com docs now redirect to docs.grok.com and describe the editor as Grok Build | docs.grok.com/build/agents-window/mcp |
| Grok Build CLI | `~/.grok/config.toml`, `[mcp_servers.<name>]`; also reads `~/.claude.json`, `~/.cursor/mcp.json` and `.mcp.json` | docs.x.ai/build/features/mcp-servers |
| VS Code | User-profile `mcp.json`, top-level `servers`, `"type": "stdio"`; `code --add-mcp '<json>'` | code.visualstudio.com/docs/agents/reference/mcp-configuration |
| LM Studio | `~/.lmstudio/mcp.json`, `mcpServers` (Cursor notation) | lmstudio.ai/docs/app/mcp |
| Gemini CLI | `~/.gemini/settings.json`, `mcpServers` | google-gemini/gemini-cli docs/tools/mcp-server.md |
| Ollama | No built-in MCP client. MCPHost reads `~/.mcphost.json` with `"type": "local"` and `command` as an array; run with `mcphost --model ollama:<model>` | github.com/mark3labs/mcphost, clickhouse.com MCP + Ollama guide |
| Windsurf | Now Devin Local (`~/.config/devin/mcp_config.json`); not automated, use the generic setup | docs.devin.ai |
