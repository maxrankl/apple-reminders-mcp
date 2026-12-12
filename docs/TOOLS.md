# Tool reference

Reminders MCP exposes eight tools. Their names and JSON shapes are the public interface: future versions only add fields.

Every tool takes a JSON object that is validated against a strict JSON Schema (`additionalProperties: false`, typed, with ranges). Each one returns JSON as text content and as `structuredContent`. Errors come back as `isError: true` with `{"error": {"code": …, "message": …}}`.

| Tool | Input | Output |
|------|-------|--------|
| `list_lists` | `include_completed_counts?` (default false) | `{lists: [{id, title, source: {title, type}, allows_modifications, writable, open_count, completed_count}], allowlist_active, now, time_zone}` |
| `list_reminders` | `list?` (title or id), `status?` `open`\|`completed`\|`all` (default `open`), `due_before?`, `due_after?`, `completed_after?`, `completed_before?`, `search?`, `limit?` (1–1000, default 200), `compact?` (default false) | `{count, truncated, reminders: [Reminder]}`, or `[CompactReminder]` with `compact` |
| `get_reminder` | `id` | `{reminder: Reminder}` |
| `create_reminder` | `list`, `title`, `notes?`, `due?`, `priority?` (0–9), `url?`, `alert_minutes_before?`, `recurrence?` | `{reminder: Reminder}` (re-read after saving) |
| `create_reminders` | `reminders`: 1–50 objects with the same fields as `create_reminder` | `{count, reminders: [Reminder]}`; all or none are created |
| `update_reminder` | `id`, `title?`, `notes?` (null clears), `due?` (null clears), `priority?`, `url?` (null clears), `list?` (moves it), `alert_minutes_before?` (null clears), `recurrence?` (null clears) | `{reminder: Reminder}` |
| `set_completed` | `id` **or** `ids` (1–50), `completed` (bool) | `{reminder: Reminder}`, or `{count, reminders: [Reminder]}` with `ids`; all or none are changed |
| `delete_reminder` | `id`, `confirm_title` (must equal the title exactly) | `{deleted: true, id, title}` |

**Reminder:** `id`, `external_id`, `list {id, title}`, `title`, `notes`, `due`, `due_type` (`"date"` \| `"date_time"` \| null), `priority`, `priority_label` (`none`/`high`/`medium`/`low`), `completed`, `completion_date`, `url`, `creation_date`, `modification_date`, `has_alarms`, `alarms`, `alert_minutes_before`, `recurrence` (summary such as `"every 2 weeks on Mon, Wed"`), `recurrence_rule`. Every key is always present, with `null` (or `[]`) where there's no value.

- `alarms`: every alarm, as `{"type": "time", "date": …}`, `{"type": "relative", "offset_minutes": -30}` or `{"type": "location", "title": …, "proximity": "enter"|"leave"|"none"}`. Keys that don't apply are `null`.
- `alert_minutes_before`: minutes between the notification and the due time, when the due date has a time and there's exactly one time alarm at or before it. Otherwise `null`.
- `recurrence_rule`: `{frequency, interval, days_of_week, days_of_month, months_of_year, end_date, occurrence_count}`, the same shape the tools accept, or `null`.

**CompactReminder** (`list_reminders` with `compact: true`): `id`, `title`, `list` (the list's title), `due`, `priority`, `completed`, `repeats`. It's meant for overviews and costs a fraction of the tokens; use `get_reminder` for every field.

In `list_lists`, `writable` says whether MCP clients may change the list: Reminders allows changes, and the list is set to Read & write in the app, and the client isn't limited with `REMINDERS_MCP_READONLY`. `completed_count` is `null` unless `include_completed_counts` is true, because counting completed reminders loads the whole history, which is slow in large libraries.

`completed_after` (inclusive) and `completed_before` (exclusive) filter by completion date, for example *"What did I get done this week?"*. They imply `status: "completed"`, and are rejected with `status: "open"`. EventKit applies the date range itself, so the old history isn't loaded.

`list_lists` also returns `now`, the Mac's current local time (`2026-12-24T18:30:00+01:00`), and `time_zone` (`Europe/Berlin`), so the model can resolve "today" or "next Monday" correctly.

## Notifications (alarms)

Reminders only notifies through an alarm; a due date on its own stays silent.

- When a reminder gets a due date **with a time**, the server adds a notification at that time. `alert_minutes_before: 30` notifies 30 minutes earlier (0–40320, up to four weeks); `alert_minutes_before: null` creates it without a notification.
- A due date **without a time** gets no notification, and `alert_minutes_before` is rejected for it.
- `update_reminder` with a new due time moves the notification and keeps its lead time. If the new due date has no time, or is cleared, the time notifications are removed so nothing rings at the old time. `alert_minutes_before: null` removes them.
- Only time notifications are replaced. Location alarms set in the Reminders app are kept.

## Repeating reminders

`recurrence` takes `{frequency, interval?, days_of_week?, days_of_month?, end_date?, occurrence_count?}` and needs a due date:

| Example | `recurrence` |
|---------|--------------|
| Every day | `{"frequency": "daily"}` |
| Every weekday | `{"frequency": "weekly", "days_of_week": ["mon", "tue", "wed", "thu", "fri"]}` |
| Every 2 weeks | `{"frequency": "weekly", "interval": 2}` |
| 1st and last day of each month | `{"frequency": "monthly", "days_of_month": [1, -1]}` |
| Every year, 5 times | `{"frequency": "yearly", "occurrence_count": 5}` |
| Daily until the end of March | `{"frequency": "daily", "end_date": "2027-03-31"}` |

`days_of_week` only works with `weekly` and `days_of_month` only with `monthly`. Without them, the reminder repeats on the due date's weekday, day or date. `end_date` includes that whole day; it can't be combined with `occurrence_count`. Pass `recurrence: null` to stop repeating. Clearing the due date of a repeating reminder is rejected unless you also pass `recurrence: null`.

What completing a repeating reminder does (move it to its next date, or mark it done) is decided by Reminders, not by this server. The self-test in the app reports which happens on your Mac.

## Several reminders at once

`create_reminders` and `set_completed` with `ids` handle up to 50 reminders in one call, so the client asks you for approval once instead of fifty times. Every item is checked first (list allowed and writable, valid fields, reminder exists); if anything is wrong, or saving fails, nothing is changed. Errors name the failing item, for example `reminders[3]: …`.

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
| `read_only` | The user set this list to Read in the app, or the client's config sets `REMINDERS_MCP_READONLY` |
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
| `create_reminder`, `create_reminders` | | | |
| `update_reminder`, `set_completed` | | | ✓ |
| `delete_reminder` | | ✓ | |

All tools set `openWorldHint: false`: they only touch the local Reminders store.
