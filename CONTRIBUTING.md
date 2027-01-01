# Contributing

Thanks for helping improve Reminders MCP! Bug reports, requests for new MCP clients, documentation fixes and pull requests are all welcome.

## Reporting a bug

Use the [bug report form](../../issues/new?template=bug_report.yml). The most useful things to include:

- your macOS version, the app version (`reminders-mcp --version`) and the MCP client you use;
- the output of **Collect diagnostics › Copy output** in the app (it contains no reminder contents, but check it for list names you'd rather not share);
- what you asked the assistant, what you expected and what happened.

**Security problems** go through private vulnerability reporting instead, see [SECURITY.md](SECURITY.md).

## Development setup

You need a Mac with Xcode 26.2 or later (or the Xcode command line tools). The platform-independent core also builds on Linux with Swift 6.2.3 or later.

```sh
git clone https://github.com/maxrankl/apple-reminders-mcp.git
cd apple-reminders-mcp
swift build
swift test
scripts/build-app.sh                       # build/Reminders MCP.app, ad-hoc signed
open "build/Reminders MCP.app"
```

Useful while developing:

- `swift run reminders-mcp --demo` serves MCP with sample data and never touches Reminders. Combine it with the [MCP Inspector](https://github.com/modelcontextprotocol/inspector): `npx @modelcontextprotocol/inspector .build/debug/reminders-mcp --demo`.
- `reminders-mcp --self-test` runs every tool against a temporary list `MCP-Test` and removes it again.
- Each rebuild with ad-hoc signing counts as a new app for macOS. Expect to re-grant Reminders access and re-approve the background service; **Re-register background service** in the app helps.
- Logs: `~/Library/Logs/Reminders MCP/reminders-mcp.log`.

## Project layout

| Path | What lives there |
|------|------------------|
| `Sources/RemindersCore` | Platform-independent logic: settings, safety policy, dates, tool schemas (`ToolCatalog.swift`), tool implementations (`ToolService.swift`), client config editing (`MCPClients.swift`). Everything here must build on Linux and should be unit-tested |
| `Sources/RemindersEventKit` | The only code that talks to EventKit |
| `Sources/RemindersMCP` | The MCP protocol layer (official Swift SDK, stdio only) |
| `Sources/RemindersAgent` | XPC between the stdio bridge and the background service |
| `Sources/RemindersApp` | The SwiftUI settings window |
| `Tests/RemindersCoreTests` | swift-testing unit tests, run on Linux and macOS in CI |

## Guidelines

- **Keep it local.** No network code, no telemetry, no new transports that open ports.
- **Public APIs only.** No AppleScript, private frameworks or reading the Reminders database.
- **Safety first.** New tools must go through `AccessPolicy` (list allowlist, read-only, delete switch) and carry correct MCP annotations. Environment variables may only narrow what the app allows.
- **Stable interface.** Tool names and JSON shapes are public. Add fields; don't rename or remove them.
- **macOS 15 compatibility.** Guard newer APIs with `if #available`.
- **Adding an MCP client:** add a case to `MCPClient` in `Sources/RemindersCore/MCPClients.swift` (display name, config path and format, optional Terminal command, docs link), cover it in `MCPClientsTests`, and document it in `docs/CLIENTS.md`. Link the client's official documentation in your pull request.
- **Dependencies and licensing.** The project is MIT-licensed. Only add dependencies under permissive, MIT-compatible licenses (MIT, BSD, Apache 2.0), and update `THIRD_PARTY_NOTICES.md` when a package in `Package.resolved` is added or bumped. Don't paste code from other projects unless its license allows it and its notice is kept.
- Write code, comments, commits and docs in English.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Make your change with tests where it makes sense, and run `swift test`.
3. Update `README.md`, `docs/` and the *Unreleased* section of `CHANGELOG.md` if behaviour changes.
4. Open a pull request and fill in the template. CI builds and tests on Linux and macOS.

For larger changes, please open an issue first so we can agree on the approach.
