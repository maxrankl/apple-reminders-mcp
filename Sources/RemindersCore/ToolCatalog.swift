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
        "Reminder id (calendarItemIdentifier) as returned by other tools. An external_id is accepted as a fallback.",
        minLength: 1)

    static let priorityProperty = integer(
        "0 = none, 1 = high, 5 = medium, 9 = low (EventKit scale 0–9).", min: 0, max: 9)

    public static let all: [ToolDefinition] = [
        ToolDefinition(
            name: ToolName.listLists.rawValue,
            title: "List reminder lists",
            description:
                "Returns every accessible Reminders list with id, title, account (source) and open/completed counts.",
            inputSchema: object([:]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.listReminders.rawValue,
            title: "List reminders",
            description:
                "Lists reminders, optionally filtered by list, status, due date range and text search. "
                + "Due filters: due_after is inclusive, due_before is exclusive; reminders without a due "
                + "date are excluded when a due filter is set. Results are sorted by due date "
                + "(completed: by completion date, newest first).",
            inputSchema: object([
                "list": string("List title or list id. Omit for all accessible lists.", minLength: 1),
                "status": string(
                    "Which reminders to return. Default: open.", enumValues: ["open", "completed", "all"]),
                "due_before": string("Only reminders due before this point. " + dateDescription),
                "due_after": string("Only reminders due at or after this point. " + dateDescription),
                "search": string("Case-insensitive text matched against title and notes.", minLength: 1),
                "limit": integer(
                    "Maximum number of reminders to return.", min: 1, max: maxLimit,
                    defaultValue: defaultLimit),
            ]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.getReminder.rawValue,
            title: "Get reminder",
            description: "Returns one reminder by id.",
            inputSchema: object(["id": idProperty], required: ["id"]),
            readOnly: true, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.createReminder.rawValue,
            title: "Create reminder",
            description: "Creates a reminder in the given list and returns it as saved.",
            inputSchema: object(
                [
                    "list": string("List title or list id.", minLength: 1),
                    "title": string("Reminder title.", minLength: 1),
                    "notes": string("Notes."),
                    "due": string("Due date. " + dateDescription),
                    "priority": priorityProperty,
                    "url": string("An absolute URL (with scheme) to attach."),
                ], required: ["list", "title"]),
            readOnly: false, destructive: false, idempotent: false),
        ToolDefinition(
            name: ToolName.updateReminder.rawValue,
            title: "Update reminder",
            description:
                "Changes fields of a reminder. Omitted fields stay unchanged; 'due', 'notes' and 'url' "
                + "accept null to clear them. 'list' moves the reminder to another list.",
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
            description: "Marks a reminder as completed (true) or open (false).",
            inputSchema: object(
                ["id": idProperty, "completed": boolean("true = completed, false = open.")],
                required: ["id", "completed"]),
            readOnly: false, destructive: false, idempotent: true),
        ToolDefinition(
            name: ToolName.deleteReminder.rawValue,
            title: "Delete reminder",
            description:
                "Permanently deletes a reminder. Only available when the user has enabled 'Allow deleting "
                + "reminders' in the Reminders MCP app, and only if confirm_title exactly matches the reminder's title.",
            inputSchema: object(
                [
                    "id": idProperty,
                    "confirm_title": string("Must equal the reminder's current title exactly."),
                ], required: ["id", "confirm_title"]),
            readOnly: false, destructive: true, idempotent: false),
    ]
}
