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

    public static let all: [ToolDefinition] = [
        ToolDefinition(
            name: ToolName.listLists.rawValue,
            title: "List reminder lists",
            description:
                "Returns the Reminders lists this server may access, with id, title, account (source), "
                + "whether the list can be changed, and open/completed counts. Call this first to learn "
                + "the exact list titles; lists the user has not allowed in the Reminders MCP app are "
                + "never shown.",
            inputSchema: object([:]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.listReminders.rawValue,
            title: "List reminders",
            description:
                "Lists reminders, optionally filtered by list, status, due date range and text search. "
                + "Defaults to open reminders in all accessible lists. Due filters: due_after is "
                + "inclusive, due_before is exclusive; reminders without a due date are excluded when a "
                + "due filter is set (e.g. today's reminders: due_after=<today>, due_before=<tomorrow>). "
                + "Results are sorted by due date, undated last (completed: by completion date, newest "
                + "first). If 'truncated' is true, narrow the filters or raise 'limit'.",
            inputSchema: object([
                "list": string("List title (as returned by list_lists, case-insensitive) or list id. Omit for all accessible lists.", minLength: 1),
                "status": string(
                    "Which reminders to return. Default: open.", enumValues: ["open", "completed", "all"]),
                "due_before": string("Only reminders due before this point. " + dateDescription),
                "due_after": string("Only reminders due at or after this point. " + dateDescription),
                "search": string("Case-insensitive substring matched against title and notes.", minLength: 1),
                "limit": integer(
                    "Maximum number of reminders to return. Keep it small when you only need an overview.", min: 1, max: maxLimit,
                    defaultValue: defaultLimit),
            ]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.getReminder.rawValue,
            title: "Get reminder",
            description:
                "Returns one reminder by id with all fields (notes, due date, priority, URL, recurrence). "
                + "Use it to re-read a reminder, for example to get its exact title before deleting it.",
            inputSchema: object(["id": idProperty], required: ["id"]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.createReminder.rawValue,
            title: "Create reminder",
            description:
                "Creates a reminder in the given list and returns it as saved, including its id. "
                + "Not idempotent: calling it twice creates two reminders. Alarms and recurrence are "
                + "not supported by this server; tags, subtasks and flags have no public API.",
            inputSchema: object(
                [
                    "list": string("List title or list id.", minLength: 1),
                    "title": string("Reminder title.", minLength: 1),
                    "notes": string("Notes."),
                    "due": string("Due date. " + dateDescription),
                    "priority": priorityProperty,
                    "url": string("An absolute URL with scheme (for example https://…) to attach."),
                ], required: ["list", "title"]),
            readOnly: false, destructive: false, idempotent: false),
        ToolDefinition(
            name: ToolName.updateReminder.rawValue,
            title: "Update reminder",
            description:
                "Changes fields of a reminder and returns it as saved. Omitted fields stay unchanged; "
                + "'due', 'notes' and 'url' accept null to clear them. 'list' moves the reminder to "
                + "another accessible list. To complete or reopen it, use set_completed.",
            inputSchema: object(
                [
                    "id": idProperty,
                    "title": string("New title.", minLength: 1),
                    "notes": nullableString("New notes, or null to clear."),
                    "due": nullableString("New due date, or null to clear. " + dateDescription),
                    "priority": priorityProperty,
                    "url": nullableString("New URL, or null to clear."),
                    "list": string("Move to this list (title or id).", minLength: 1),
                ], required: ["id"]),
            readOnly: false, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.setCompleted.rawValue,
            title: "Complete or reopen reminder",
            description:
                "Marks a reminder as completed (true) or open again (false) and returns it. For a "
                + "repeating reminder, Reminders may advance it to its next occurrence.",
            inputSchema: object(
                ["id": idProperty, "completed": boolean("true = completed, false = open.")],
                required: ["id", "completed"]),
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
