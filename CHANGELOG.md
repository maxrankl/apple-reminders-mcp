# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- App icon and logo (`docs/images/logo.svg`, rendered by `scripts/render-icons.py`).

### Changed

- Shorter README focused on the pitch and installation; details moved to `docs/`.

## [0.1.0]

First public release.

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

[Unreleased]: https://github.com/maxrankl/apple-reminders-mcp/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/maxrankl/apple-reminders-mcp/releases/tag/v0.1.0
