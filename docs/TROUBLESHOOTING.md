# Troubleshooting

| Symptom | Fix |
|---------|-----|
| `access_denied` | Open the app and grant access, or allow **Reminders MCP** in **System Settings › Privacy & Security › Reminders** |
| "background service could not be reached" | In the app: turn on **Allow MCP clients to connect**, approve **Reminders MCP** in **System Settings › General › Login Items & Extensions**, click **Re-register background service**, then **Test connection**. Still failing? **Collect diagnostics › Copy output** and attach it to a [bug report](../../../issues/new/choose) |
| The client doesn't show the tools | Check that the app shows *Configured* for your client, then fully restart the client. Claude Desktop's log is in `~/Library/Logs/Claude/`, Grok Build's in `~/.grok/logs/mcp/` |
| "Add to …" says the file isn't plain JSON | Your config file contains comments. Use **Copy configuration** and paste the entry by hand |
| A list is missing | It isn't selected in the app, or it's excluded by `REMINDERS_MCP_LISTS` |
| `not_found` for an id that worked before | The local id changed after a full sync. List the reminders again |
| Everything stopped working after an update | Ad-hoc signed builds count as a new app after an update: re-grant Reminders access, re-approve the background service, and restart your AI app |
| Where are the logs? | `~/Library/Logs/Reminders MCP/reminders-mcp.log` (never contains reminder notes). **Collect diagnostics** shows the last lines |
| Start over | Remove **Reminders MCP** in Privacy & Security › Reminders and in Login Items, then open the app again |

## Uninstall

In the app, use **Remove from …** for each client and turn off **Allow MCP clients to connect**. Then quit it and move **Reminders MCP.app** to the Trash. Optionally remove `~/Library/Logs/Reminders MCP` and the settings with `defaults delete io.github.maxrankl.reminders-mcp`.
