# Configuration

## In the app (recommended)

| Setting | Default | Effect |
|---------|---------|--------|
| Access, per list | **Hidden** | **Hidden**: invisible to every tool. **Read**: visible, but creating, editing, completing, deleting or moving reminders into it returns `read_only` (`list_lists` shows `"writable": false`). **Read & write**: full access (deleting only if allowed below) |
| Hide lists I haven't allowed, including new ones | **on** | When off, every list (including lists you create later) is visible. Setting a list to Hidden turns it back on |
| Allow deleting reminders | off | `delete_reminder` returns `delete_disabled` unless on |
| Allow MCP clients to connect | off | Registers the on-demand background service |

To change several lists at once, tick the checkbox in front of each (or **Select all** above the lists; clicking a list name works too) and click **Hidden**, **Read** or **Read & write** below them. A list that Reminders itself doesn't let you change (for example a subscribed list) shows as Read at most.

There's no global read-only switch any more: set the lists to **Read** instead (tick **Select all**, then **Read**). If you had turned on read-only in an earlier version, the app converts it the first time it shows your lists: every visible list becomes Read, so nothing gets more access. For one client only, `REMINDERS_MCP_READONLY=1` (below) still makes everything read-only.

Changes take effect on the next tool call. You don't need to restart your AI app.

### Check for updates

**Diagnostics › Check for updates** asks GitHub for the latest release and, if it's newer, offers to open its release page. This is the only network request Reminders MCP ever makes: one anonymous HTTPS request to `api.github.com`, only when you click the button, without cookies. Nothing is downloaded or installed for you. To update, download the new release, replace the app in Applications and open it. Because releases aren't notarized, macOS then asks again for Reminders access and the background service.

## Environment variables (optional, in the client's config)

These can only **narrow** what the app allows, never widen it:

| Variable | Effect |
|----------|--------|
| `REMINDERS_MCP_LISTS=Work,Errands` | Only lists with these exact titles (comma-separated). If set but empty, **no** list is accessible |
| `REMINDERS_MCP_READONLY=1` | Read-only, whatever the app says. Unrecognised values count as `1` |
| `REMINDERS_MCP_ALLOW_DELETE=0` | Forces delete off even if the app enables it. (`=1` only matters in direct mode without the app; it never overrides the app's setting) |
| `REMINDERS_MCP_DIRECT=1` | Skip the background service and use EventKit inside the `--stdio` process (see [How it works](ARCHITECTURE.md)) |

This is handy to give different clients different rights, for example a read-only setup for one app:

```json
"apple-reminders": {
  "command": "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp",
  "args": ["--stdio"],
  "env": { "REMINDERS_MCP_READONLY": "1", "REMINDERS_MCP_LISTS": "Work" }
}
```
