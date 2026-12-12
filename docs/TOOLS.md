# Tool reference

Reminders MCP exposes seven tools. Their names and JSON shapes are the public interface: future versions only add fields.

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

**URLs** must be absolute with a scheme such as `https:`. The schemes `file`, `javascript`, `vbscript`, `data` and `applescript` are rejected.

## IDs and iCloud sync

- `id` is `calendarItemIdentifier`, a local id on this Mac. Apple: *"A full sync with the calendar will lose this identifier."* After an iCloud reset or a full re-sync, old ids return `not_found`. Call `list_reminders` again to get the current ones.
- `external_id` is `calendarItemExternalIdentifier`, the server's id, which is shared across devices. Apple notes that duplicates are possible (for example an item imported into several lists), and that for Exchange accounts it differs between devices for reminders. Every tool accepts it as a fallback for `id`. If it matches more than one reminder, the tool asks for `id`.
- Lists are identified by `calendarIdentifier`, which can also change after a full sync. If that happens, re-select the list in the app.

## Error codes

Every error is returned as a tool result with `isError: true` and the body `{"error": {"code": "…", "message": "…"}}`. The message is written for the model and the user, and usually says how to fix the problem.

| Code | Meaning |
|------|---------|
| `access_denied` | macOS has not granted Reminders access to the app |
| `read_only` | The server is in read-only mode (app setting or `REMINDERS_MCP_READONLY`) |
| `delete_disabled` | Deleting is switched off in the app (or with `REMINDERS_MCP_ALLOW_DELETE=0`) |
| `list_not_allowed` | The list exists but is not among the lists the user allowed |
| `list_not_writable` | The list is read-only in Reminders (for example a subscribed or shared list) |
| `ambiguous_list` | Several allowed lists have this title; pass the list id instead |
| `not_found` | No such list or reminder in an allowed list (ids can change after a full sync) |
| `invalid_argument` | An argument is missing, has the wrong type, is out of range or can't be parsed |
| `confirmation_mismatch` | `confirm_title` doesn't exactly match the reminder's title; nothing was deleted |
| `unknown_tool` | The tool name doesn't exist |
| `store_error` | EventKit reported an error while reading or saving |

## Annotations

| Tool | `readOnlyHint` | `destructiveHint` | `idempotentHint` |
|------|:-:|:-:|:-:|
| `list_lists`, `list_reminders`, `get_reminder` | ✓ | | ✓ |
| `create_reminder` | | | |
| `update_reminder`, `set_completed` | | | ✓ |
| `delete_reminder` | | ✓ | |

All tools set `openWorldHint: false`: they only touch the local Reminders store.
