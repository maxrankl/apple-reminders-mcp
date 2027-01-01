<p align="center">
  <img src="docs/images/logo.svg" width="128" height="128" alt="Reminders MCP logo">
</p>

<h1 align="center">Reminders MCP</h1>

<p align="center">
  <strong>Let AI assistants read and manage your Apple Reminders, on your Mac, with your rules.</strong>
</p>

<p align="center">
  <a href="../../releases/latest">Download</a> ·
  <a href="docs/CLIENTS.md">Connect your AI app</a> ·
  <a href="docs/TOOLS.md">Tools</a> ·
  <a href="docs/TROUBLESHOOTING.md">Troubleshooting</a>
</p>

Reminders MCP is a small Mac app that connects Apple Reminders to AI assistants through the [Model Context Protocol](https://modelcontextprotocol.io). Ask *"What's due this week in my Work list?"* or *"Remind me to call the dentist tomorrow at 9"*, and your assistant can answer or make the change for you.

- **You stay in control.** The assistant only sees the lists you tick. You can make each list read-only, and deleting is off unless you turn it on.
- **Local and private.** No account, no cloud service, no telemetry, no open ports. The only time it goes online is when you click **Check for updates**. Reminders still syncs through iCloud as usual.
- **Works with your AI app.** One-click setup for Claude Desktop, ChatGPT desktop / Codex, Cursor, Grok Build, VS Code, LM Studio, Gemini CLI and Ollama (via MCPHost), plus a ready-to-paste command for Claude Code. Any other MCP client works too.
- **Built on Apple's public APIs only.** Universal app for Apple silicon and Intel, macOS 15 or later.

> Whatever a tool returns, such as a reminder's title and notes, goes to your AI app, and most AI apps send it to their model in the cloud. Only tick the lists you're comfortable sharing. Details in [SECURITY.md](SECURITY.md).

## Install

### Option A: download the app (recommended)

1. Download **Reminders-MCP.dmg** from the [latest release](../../releases/latest) and open it.
2. Drag **Reminders MCP** onto the **Applications** folder in the window that appears, then eject the disk image.
3. Open Reminders MCP from Applications. The app isn't notarized by Apple, so macOS blocks the first launch: go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

To update, do the same with the new version and choose **Replace**, then open the app once so it can reconnect its background service. Prefer a zip? **Reminders-MCP.zip** in the same release contains the same app. Optionally, check the download against its checksum: `shasum -a 256 -c Reminders-MCP.dmg.sha256`.

### Option B: build it yourself

You need a Mac with Xcode 26.2 or later (or just the Xcode command line tools: `xcode-select --install`).

```sh
git clone https://github.com/maxrankl/apple-reminders-mcp.git
cd apple-reminders-mcp
scripts/build-app.sh                 # also: scripts/build-dmg.sh for the installer disk image
mv "build/Reminders MCP.app" /Applications/
open "/Applications/Reminders MCP.app"
```

A build made on your own Mac opens without the Gatekeeper warning.

### Set it up

In the app:

1. **Grant access** to Reminders.
2. **Set each list's access** to Hidden, Read or Read & write. Tick several lists to change them in one go. Optionally turn on **Allow deleting reminders**.
3. Turn on **Allow MCP clients to connect** and approve it if macOS asks (**System Settings › General › Login Items & Extensions**). Click **Test connection**.
4. Under **Connect an MCP client**, pick your AI app and click **Add to …**, or copy the command shown.
5. Restart your AI app and ask it about your reminders.

Step-by-step instructions for each AI app are in **[docs/CLIENTS.md](docs/CLIENTS.md)**.

## What your assistant can do

List your lists, find reminders (by list, status, due date or text), read one, create, edit or move it, mark it done or open again, and delete it (if you allowed that, with the exact title as confirmation). Reminders with a time notify you, optionally earlier, and can repeat (daily, on weekdays, monthly and so on). Several reminders can be created or completed in one step. See [docs/TOOLS.md](docs/TOOLS.md) for the details.

Apple doesn't offer a public API for list sections, tags, subtasks or flags, so those aren't available.

## Learn more

| | |
|---|---|
| [docs/CLIENTS.md](docs/CLIENTS.md) | Setup for every supported AI app |
| [docs/CONFIGURATION.md](docs/CONFIGURATION.md) | App settings and optional environment variables |
| [docs/TOOLS.md](docs/TOOLS.md) | Tool reference, date formats, ids and error codes |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How it works, why there's a background service, project layout |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | Common problems, logs and uninstalling |
| [SECURITY.md](SECURITY.md) | Threat model and how to report a vulnerability |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Development setup and guidelines |
| [CHANGELOG.md](CHANGELOG.md) | Release history |

## License

[MIT](LICENSE). The app bundles open-source Swift packages under the Apache 2.0 and MIT licenses; their notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and inside the app at `Contents/Resources/`.

Reminders MCP is an independent project and is not affiliated with or endorsed by Apple or any AI company named here. Apple Reminders is a trademark of Apple Inc.
