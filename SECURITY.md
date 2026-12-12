# Security

Reminders MCP gives an AI assistant access to your Apple Reminders. This page explains what it
protects, how, and where its limits are, so you can decide which lists and permissions to allow.

## Reporting a vulnerability

Please report security problems privately through GitHub:
**Security › Report a vulnerability** on this repository
([private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)).
Do not open a public issue for them. You will get an answer as soon as possible; fixes are
released as a new version with a note in the release.

Only the latest release is supported.

## How it works

```
MCP client (e.g. Claude) ──stdio──▶ reminders-mcp --stdio  ──XPC (launchd)──▶  reminders-mcp --agent ──▶ EventKit
                                     (bridge, started by       (Mach service,     (holds the Reminders
                                      the MCP client)           local only)        permission)
```

- **Local only.** The project opens no sockets or ports, and the MCP bridge and background agent
  make no network requests. The single exception is the settings app's **Check for updates**
  button: when the user clicks it, the app sends one anonymous HTTPS GET to
  `api.github.com/repos/maxrankl/apple-reminders-mcp/releases/latest` (ephemeral session, no
  cookies, no reminder data) and only opens a release page of this repository on github.com in
  the browser. Nothing is downloaded or installed, and nothing runs automatically. The MCP
  client talks to the bridge over stdin/stdout; the bridge talks to the background agent over a
  launchd Mach service (XPC), which is not reachable from other machines. The official MCP Swift
  SDK contains HTTP transport code, but this project never creates one (only `StdioTransport`).
  The app is not sandboxed, so this is a property of the code, not something macOS enforces.
- **macOS permission.** Only the app (and its background agent) holds the Reminders permission,
  not the MCP client. Unless you use `REMINDERS_MCP_DIRECT=1`, the client never gets direct
  access to EventKit.
- **Enforced in the agent.** The access set per list (Hidden, Read, Read & write) and the delete switch are
  checked inside the background agent on every call, using the settings saved by the app. The
  bridge only forwards calls.
- **Environment variables can only narrow access.** `REMINDERS_MCP_LISTS`,
  `REMINDERS_MCP_READONLY` and `REMINDERS_MCP_ALLOW_DELETE=0` come from whichever process starts
  the bridge, so they can only take permissions away. They can never enable delete, make a Read
  list writable or show a list that is hidden in the app.
- **XPC peer check.** Bridge and agent accept each other only if the other side has the same
  code signature: for Developer ID builds the same identifier and Team ID; for the default
  ad-hoc-signed builds the same identifier *and* the exact same executable (code directory hash
  of one of the binary's architecture slices). After the app is updated on disk, the agent exits
  and launchd starts the new version; restart the MCP client after an update.
- **Fail-closed defaults.** A fresh install exposes no list and has delete switched off,
  and unreadable settings fall back to these defaults. An unrecognised `REMINDERS_MCP_READONLY`
  value counts as read-only.
- **Input validation.** Unknown tool arguments are rejected, numbers are range-checked, dates
  are parsed strictly, and `delete_reminder` also requires `confirm_title` to equal the
  reminder's exact title. Reminder URLs with the schemes `file`, `javascript`, `vbscript`,
  `data` and `applescript` are rejected.
- **Client configuration.** When you click **Add to …** in the app, it edits only its own
  `apple-reminders` entry in that client's config file, writes atomically, keeps a backup copy
  next to the file, and refuses files it can't parse. It never adds environment variables.
- **Logs** are written to `~/Library/Logs/Reminders MCP/` with permissions for your user only.
  They may contain list names, reminder ids and error messages, but not reminder notes.

## What it does not protect against

- **Other programs running as you.** Any program running under your macOS user can start
  `reminders-mcp --stdio` (this is how every MCP client uses it) and then do whatever you
  allowed in the app. Such a program could also change the app's settings
  (`defaults write io.github.maxrankl.reminders-mcp …`). This is the same trust model as every
  local MCP server: the boundary is your user account. Keep the list access and the delete
  switch as narrow as you need.
- **Prompt injection.** Reminder titles, notes and URLs are passed to the AI model as data. Text
  in a reminder, especially in a list that is **shared with other people**, could try to make
  the model do something else, such as completing, moving or deleting other reminders. The
  server tells the model to treat reminder content as data, but no model follows that reliably.
  To limit the impact:
  - only select the lists the assistant needs, and avoid lists that others can write to;
  - leave **Allow deleting reminders** off unless you need it;
  - set lists to **Read** when the assistant only needs to read them;
  - keep your MCP client's approval prompts on for write tools.
- **A compromised Mac or MCP client.** If the MCP client itself is malicious, it can use every
  tool you allowed.
- **Unsigned builds.** Release builds are ad-hoc signed and not notarized. Check the
  `Reminders-MCP.zip.sha256` checksum published with each release, or build from source with
  `scripts/build-app.sh`.

## Supply chain

- Dependencies are pinned to exact revisions in `Package.resolved`, and CI builds with
  `--force-resolved-versions`, so a build fails instead of picking up other versions.
- GitHub Actions are pinned to full commit SHAs, jobs run with read-only tokens, and only the
  release job (for `v*` tags) may write to the repository. Dependabot proposes updates for both.
- Developer ID builds (`SIGN_IDENTITY=… scripts/build-app.sh`) use the hardened runtime with a
  single entitlement, `com.apple.security.personal-information.calendars`, which EventKit needs.
