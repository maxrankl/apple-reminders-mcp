# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- **macOS 15 or later is now required.** The MCP Swift SDK 1.x doesn't support older versions. On macOS 13 or 14, stay on 0.2.0.
- Updated the MCP Swift SDK from 0.12.1 to 1.0.0. The server now also speaks MCP revision 2026-07-28; clients on older revisions work as before. Building from source needs Xcode 26.2 or later.

## [0.2.0] - 2026-12-13

First public release.

### Added

- **Notifications for timed reminders:** `create_reminder` and `update_reminder` add an alarm at the due time. `alert_minutes_before` sets an earlier one, or `null` sets none. Changing the due time moves the alarm.
- **Repeating reminders:** `recurrence` on `create_reminder` and `update_reminder`: daily, weekly on given weekdays, monthly on given days, or yearly, with an interval, end date or count. `null` stops the repeat.
- **Batch tools:** `create_reminders` creates up to 50 reminders in one call, and `set_completed` accepts `ids` for up to 50 reminders. Both are all-or-nothing.
- `list_lists` returns the Mac's current local time (`now`) and `time_zone`, so relative dates like "tomorrow" resolve correctly. It also returns `writable` for each list.
- `list_reminders` takes `compact: true` for a short shape per reminder, and `completed_after` / `completed_before` to filter by completion date.
- Reminder output gains `alarms`, `alert_minutes_before` and `recurrence_rule`.
- **Access per list** in the app: each list has a checkbox and an **Access** menu (Hidden, Read, Read & write). Tick several lists, or use **Select all**, to set their access in one go.
- **Installer disk image:** releases include **Reminders-MCP.dmg**. Open it and drag the app onto Applications. The zip is still published.
- **Check for updates** button in the app. It makes one HTTPS request to GitHub, only when clicked, and opens the release page if a newer version exists. Nothing is downloaded or installed automatically, and the MCP server itself stays offline.
- The self-test checks alarms, recurrence and the batch tools, and reports what completing a repeating reminder does on this Mac.
- App icon and logo, MIT license (`LICENSE`) and `THIRD_PARTY_NOTICES.md`. Both license files ship inside the app.

### Changed

- The global **Read-only** switch is replaced by access per list. A read-only setting from a 0.1 build is converted the first time the app shows your lists: every visible list becomes Read. `REMINDERS_MCP_READONLY=1` still works per client.
- `list_lists` no longer loads the completed history: `completed_count` is `null` unless you pass `include_completed_counts: true`.
- Shorter README. The details moved to `docs/`.

### Fixed

- Reminders created with a due time could stay silent, because a due date alone doesn't make Reminders notify. That takes an alarm.
- After an update, the app registers the background service again by itself. Before, launchd could keep refusing to start the agent of the replaced build (*spawn failed*, exit code 78), and MCP clients waited forever. **Test connection** also re-registers once before reporting a failure.
- The MCP bridge fails within about 5 seconds with a clear message when the background service can't be reached, instead of waiting 60 seconds on every call.

## [0.1.0]

Development builds; not published as a release.

### Added

- Seven MCP tools for Apple Reminders: `list_lists`, `list_reminders`, `get_reminder`, `create_reminder`, `update_reminder`, `set_completed` and `delete_reminder`, with strict JSON Schemas, structured output and MCP tool annotations.
- Settings app to grant Reminders access, choose the lists MCP clients may see, switch on read-only mode or deleting, and run a self-test and diagnostics.
- On-demand background service (launchd + XPC), so macOS grants Reminders access to the app itself, whichever MCP client is used.
- One-click setup for Claude Desktop, ChatGPT desktop / Codex, Cursor / Grok Build, Grok Build CLI, VS Code, LM Studio, Gemini CLI and Ollama via MCPHost, plus copy-paste Terminal commands for Claude Code, Codex, Grok Build and VS Code.
- `--client-config` command line option that prints the setup for any supported client.
- `--demo` mode with sample data for trying the protocol without touching Reminders (also on Linux).
- Universal (Apple silicon and Intel) app for macOS 13 or later, published with a SHA-256 checksum.

### Security

- Environment variables can only narrow the access granted in the app.
- XPC peers are checked by code signature, including the exact binary for ad-hoc signed builds.
- URLs with `file:`, `javascript:` and similar schemes are rejected; logs are private to the user.
- See [SECURITY.md](https://github.com/maxrankl/apple-reminders-mcp/blob/main/SECURITY.md) for the threat model.

[Unreleased]: https://github.com/maxrankl/apple-reminders-mcp/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/maxrankl/apple-reminders-mcp/releases/tag/v0.2.0
