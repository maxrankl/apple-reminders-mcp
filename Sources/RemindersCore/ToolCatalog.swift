import Foundation

/// Protocol-independent description of a tool. The MCP layer converts it to the SDK's
/// `Tool` type.
public struct ToolDefinition: Sendable, Equatable {
    public let name: String
    public let title: String
    public let description: String
    public let inputSchema: JSONValue
    public let readOnly: Bool
    public let destructive: Bool
    public let idempotent: Bool
}

public enum ToolName: String, CaseIterable, Sendable {
    case listLists = "list_lists"
    case listReminders = "list_reminders"
    case getReminder = "get_reminder"
    case createReminder = "create_reminder"
    case createReminders = "create_reminders"
    case updateReminder = "update_reminder"
    case setCompleted = "set_completed"
    case deleteReminder = "delete_reminder"

    public var isWrite: Bool {
        switch self {
        case .listLists, .listReminders, .getReminder: return false
        default: return true
        }
    }
}

/// JSON Schema (draft 2020-12 compatible subset) for every tool input.
public enum ToolCatalog {
    public static let maxLimit = 1000
    /// Most reminders one batch call may create or change.
    public static let maxBatch = 50
    /// Longest alert lead time: four weeks, in minutes.
    public static let maxAlertMinutes = 40_320
    public static let defaultLimit = 200

    static let dateDescription =
        "ISO 8601. 'YYYY-MM-DD' means a day without time; 'YYYY-MM-DDTHH:MM[:SS]' with optional "
        + "'Z' or '±HH:MM' offset means a date with time (no offset = system time zone)."

    static func object(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(required.map { .string($0) }),
            "additionalProperties": .bool(false),
        ])
    }

    static func string(_ description: String, minLength: Int? = nil, enumValues: [String]? = nil)
        -> JSONValue
    {
        var schema: [String: JSONValue] = [
            "type": .string("string"), "description": .string(description),
        ]
        if let minLength { schema["minLength"] = .number(Double(minLength)) }
        if let enumValues { schema["enum"] = .array(enumValues.map { .string($0) }) }
        return .object(schema)
    }

    static func nullableString(_ description: String) -> JSONValue {
        .object(["type": .array([.string("string"), .string("null")]), "description": .string(description)])
    }

    static func integer(_ description: String, min: Int, max: Int, defaultValue: Int? = nil) -> JSONValue {
        var schema: [String: JSONValue] = [
            "type": .string("integer"), "description": .string(description),
            "minimum": .number(Double(min)), "maximum": .number(Double(max)),
        ]
        if let defaultValue { schema["default"] = .number(Double(defaultValue)) }
        return .object(schema)
    }

    static func boolean(_ description: String) -> JSONValue {
        .object(["type": .string("boolean"), "description": .string(description)])
    }

    static let idProperty = string(
        "Reminder id as returned by list_reminders or create_reminder. An external_id is accepted as a fallback. Ids can change after a full iCloud sync; if one is not found, list the reminders again.",
        minLength: 1)

    static let priorityProperty = integer(
        "0 = none, 1 = high, 5 = medium, 9 = low (EventKit scale 0–9).", min: 0, max: 9)

    static func array(_ items: JSONValue, _ description: String, minItems: Int = 1, maxItems: Int? = nil) -> JSONValue {
        var schema: [String: JSONValue] = [
            "type": .string("array"), "description": .string(description), "items": items,
            "minItems": .number(Double(minItems)),
        ]
        if let maxItems { schema["maxItems"] = .number(Double(maxItems)) }
        return .object(schema)
    }

    static func alertProperty(create: Bool) -> JSONValue {
        .object([
            "type": .array([.string("integer"), .string("null")]),
            "minimum": .number(0),
            "maximum": .number(Double(maxAlertMinutes)),
            "description": .string(
                create
                    ? "Minutes before the due time to notify (0 = at the due time). Needs a due date WITH a "
                        + "time. Default when 'due' has a time: 0, so the reminder notifies; null = no "
                        + "notification."
                    : "Minutes before the due time to notify (0 = at the due time), or null to remove the "
                        + "time alerts. Needs a due date with a time. When omitted and 'due' changes, the "
                        + "alert keeps its lead time (or is added at the due time); it is removed when the "
                        + "due date is cleared or has no time."),
        ])
    }

    static func recurrenceProperty(nullable: Bool) -> JSONValue {
        var description =
            "Repeat rule; needs a due date. Examples: every day {\"frequency\":\"daily\"}; every "
            + "weekday {\"frequency\":\"weekly\",\"days_of_week\":[\"mon\",\"tue\",\"wed\",\"thu\",\"fri\"]}; "
            + "every 2 weeks {\"frequency\":\"weekly\",\"interval\":2}; on the 1st and 15th "
            + "{\"frequency\":\"monthly\",\"days_of_month\":[1,15]}. Without days, it repeats on the "
            + "due date's weekday, day or date."
        if nullable { description += " null removes the repeat." }
        return .object([
            "type": nullable ? .array([.string("object"), .string("null")]) : .string("object"),
            "description": .string(description),
            "properties": .object([
                "frequency": string("How often.", enumValues: ["daily", "weekly", "monthly", "yearly"]),
                "interval": integer("Every n days/weeks/months/years. Default 1.", min: 1, max: 999),
                "days_of_week": array(
                    string("Weekday.", enumValues: Weekday.names),
                    "Only with frequency 'weekly': the weekdays it repeats on.", maxItems: 7),
                "days_of_month": array(
                    integer("Day of the month; -1 is the last day.", min: -31, max: 31),
                    "Only with frequency 'monthly': the days of the month it repeats on.", maxItems: 31),
                "end_date": string("Last day it may repeat (YYYY-MM-DD). Omit to repeat forever."),
                "occurrence_count": integer("Stop after this many occurrences. Not together with end_date.", min: 1, max: 999),
            ]),
            "required": .array([.string("frequency")]),
            "additionalProperties": .bool(false),
        ])
    }

    static let createProperties: [String: JSONValue] = [
        "list": string("List title or list id.", minLength: 1),
        "title": string("Reminder title.", minLength: 1),
        "notes": string("Notes."),
        "due": string("Due date. " + dateDescription),
        "priority": priorityProperty,
        "url": string("An absolute URL with scheme (for example https://…) to attach."),
        "alert_minutes_before": alertProperty(create: true),
        "recurrence": recurrenceProperty(nullable: false),
    ]

    public static let all: [ToolDefinition] = [
        ToolDefinition(
            name: ToolName.listLists.rawValue,
            title: "List reminder lists",
            description:
                "Returns the Reminders lists this server may access, with id, title, account (source), "
                + "whether you may change it ('writable'; the user can make single lists read-only), "
                + "the number of open reminders, plus the Mac's current local time ('now') and time zone. "
                + "Call this first to learn the exact list titles and today's date; lists the user has "
                + "not allowed in the Reminders MCP app are never shown.",
            inputSchema: object([
                "include_completed_counts": boolean(
                    "Also count completed reminders (completed_count; otherwise null). Slower in large libraries.")
            ]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.listReminders.rawValue,
            title: "List reminders",
            description:
                "Lists reminders, optionally filtered by list, status, due date range and text search. "
                + "Defaults to open reminders in all accessible lists. Due filters: due_after is "
                + "inclusive, due_before is exclusive; reminders without a due date are excluded when a "
                + "due filter is set (e.g. today's reminders: due_after=<today>, due_before=<tomorrow>). "
                + "completed_after/completed_before filter by completion date and imply status "
                + "'completed' (e.g. what was done this week). "
                + "Results are sorted by due date, undated last (completed: by completion date, newest "
                + "first). 'compact': true returns only id, title, list, due, priority, completed and "
                + "repeats per reminder, which is best for overviews. If 'truncated' is true, narrow the "
                + "filters or raise 'limit'.",
            inputSchema: object([
                "list": string("List title (as returned by list_lists, case-insensitive) or list id. Omit for all accessible lists.", minLength: 1),
                "status": string(
                    "Which reminders to return. Default: open.", enumValues: ["open", "completed", "all"]),
                "due_before": string("Only reminders due before this point. " + dateDescription),
                "due_after": string("Only reminders due at or after this point. " + dateDescription),
                "completed_after": string("Only reminders completed at or after this point. " + dateDescription),
                "completed_before": string("Only reminders completed before this point. " + dateDescription),
                "search": string("Case-insensitive substring matched against title and notes.", minLength: 1),
                "compact": boolean("Return a short shape per reminder (id, title, list, due, priority, completed, repeats). Default false."),
                "limit": integer(
                    "Maximum number of reminders to return. Keep it small when you only need an overview.", min: 1, max: maxLimit,
                    defaultValue: defaultLimit),
            ]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.getReminder.rawValue,
            title: "Get reminder",
            description:
                "Returns one reminder by id with all fields (notes, due date, priority, URL, alarms, recurrence). "
                + "Use it to re-read a reminder, for example to get its exact title before deleting it.",
            inputSchema: object(["id": idProperty], required: ["id"]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.createReminder.rawValue,
            title: "Create reminder",
            description:
                "Creates a reminder in the given list and returns it as saved, including its id. "
                + "A due date with a time gets a notification at that time unless alert_minutes_before "
                + "says otherwise; a date without a time gets none. 'recurrence' makes it repeat. Not "
                + "idempotent: calling it twice creates two reminders. For several reminders at once "
                + "use create_reminders. Tags, subtasks and flags have no public API.",
            inputSchema: object(createProperties, required: ["list", "title"]),
            readOnly: false, destructive: false, idempotent: false),
        ToolDefinition(
            name: ToolName.createReminders.rawValue,
            title: "Create several reminders",
            description:
                "Creates up to \(maxBatch) reminders in one call (for example a shopping list) and "
                + "returns them as saved. Each item takes the same fields as create_reminder. All items "
                + "are checked first; if any is invalid or saving fails, none is created.",
            inputSchema: object(
                [
                    "reminders": array(
                        object(createProperties, required: ["list", "title"]),
                        "The reminders to create.", maxItems: maxBatch)
                ], required: ["reminders"]),
            readOnly: false, destructive: false, idempotent: false),
        ToolDefinition(
            name: ToolName.updateReminder.rawValue,
            title: "Update reminder",
            description:
                "Changes fields of a reminder and returns it as saved. Omitted fields stay unchanged; "
                + "'due', 'notes', 'url', 'alert_minutes_before' and 'recurrence' accept null to clear "
                + "them. 'list' moves the reminder to another accessible list. To complete or reopen "
                + "it, use set_completed.",
            inputSchema: object(
                [
                    "id": idProperty,
                    "title": string("New title.", minLength: 1),
                    "notes": nullableString("New notes, or null to clear."),
                    "due": nullableString("New due date, or null to clear. " + dateDescription),
                    "priority": priorityProperty,
                    "url": nullableString("New URL, or null to clear."),
                    "list": string("Move to this list (title or id).", minLength: 1),
                    "alert_minutes_before": alertProperty(create: false),
                    "recurrence": recurrenceProperty(nullable: true),
                ], required: ["id"]),
            readOnly: false, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.setCompleted.rawValue,
            title: "Complete or reopen reminder",
            description:
                "Marks a reminder as completed (true) or open again (false) and returns it. Pass 'id' "
                + "for one reminder, or 'ids' for up to \(maxBatch) at once (all or none are changed; "
                + "the result is then {count, reminders}). For a repeating reminder, Reminders may "
                + "advance it to its next occurrence instead.",
            inputSchema: object(
                [
                    "id": idProperty,
                    "ids": array(
                        string("Reminder id.", minLength: 1),
                        "Several reminder ids, instead of 'id'.", maxItems: maxBatch),
                    "completed": boolean("true = completed, false = open."),
                ],
                required: ["completed"]),
            readOnly: false, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.deleteReminder.rawValue,
            title: "Delete reminder",
            description:
                "Permanently deletes a reminder; this cannot be undone. Works only when the user has "
                + "enabled 'Allow deleting reminders' in the Reminders MCP app (otherwise the error code "
                + "is delete_disabled), and only if confirm_title exactly matches the reminder's current "
                + "title. Prefer set_completed unless the user explicitly asked to delete.",
            inputSchema: object(
                [
                    "id": idProperty,
                    "confirm_title": string("Must equal the reminder's current title exactly (case and spaces included). Use get_reminder to read it."),
                ], required: ["id", "confirm_title"]),
            readOnly: false, destructive: true, idempotent: false),
    ]
}
