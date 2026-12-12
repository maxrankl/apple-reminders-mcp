import Foundation

// JSON shapes returned by the tools. Keys are snake_case and always present; absent
// values are encoded as `null` so that clients see a stable shape.

public struct ListOutput: Encodable, Equatable, Sendable {
    public struct Source: Encodable, Equatable, Sendable {
        public let title: String
        public let type: String
    }

    public let id: String
    public let title: String
    public let source: Source
    public let allowsModifications: Bool
    public let openCount: Int
    public let completedCount: Int

    enum CodingKeys: String, CodingKey {
        case id, title, source
        case allowsModifications = "allows_modifications"
        case openCount = "open_count"
        case completedCount = "completed_count"
    }

    public init(_ list: ListRecord, openCount: Int, completedCount: Int) {
        id = list.id
        title = list.title
        source = Source(title: list.sourceTitle, type: list.sourceType)
        allowsModifications = list.allowsModifications
        self.openCount = openCount
        self.completedCount = completedCount
    }
}

public struct ReminderOutput: Encodable, Equatable, Sendable {
    public struct ListRef: Encodable, Equatable, Sendable {
        public let id: String
        public let title: String
    }

    public let id: String
    public let externalId: String?
    public let list: ListRef
    public let title: String
    public let notes: String?
    public let due: String?
    /// `"date"` (no time of day), `"date_time"`, or `null` when there is no due date.
    public let dueType: String?
    public let priority: Int
    public let priorityLabel: String
    public let completed: Bool
    public let completionDate: String?
    public let url: String?
    public let creationDate: String?
    public let modificationDate: String?
    public let hasAlarms: Bool
    public let recurrence: String?

    enum CodingKeys: String, CodingKey {
        case id
        case externalId = "external_id"
        case list, title, notes, due
        case dueType = "due_type"
        case priority
        case priorityLabel = "priority_label"
        case completed
        case completionDate = "completion_date"
        case url
        case creationDate = "creation_date"
        case modificationDate = "modification_date"
        case hasAlarms = "has_alarms"
        case recurrence
    }

    public init(_ r: ReminderRecord, codec: DateCodec) {
        id = r.id
        externalId = r.externalId
        list = ListRef(id: r.listId, title: r.listTitle)
        title = r.title
        notes = r.notes
        due = r.due.map { codec.format($0) }
        dueType = r.due.map { $0.isDateOnly ? "date" : "date_time" }
        priority = r.priority
        priorityLabel = Priority.label(for: r.priority)
        completed = r.completed
        completionDate = r.completionDate.map { codec.format($0) }
        url = r.url
        creationDate = r.creationDate.map { codec.format($0) }
        modificationDate = r.modificationDate.map { codec.format($0) }
        hasAlarms = r.hasAlarms
        recurrence = RecurrenceSummary.describe(r.recurrence, codec: codec)
    }

    // Explicit encoding so that nil values are written as JSON null instead of omitted.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(externalId, forKey: .externalId)
        try c.encode(list, forKey: .list)
        try c.encode(title, forKey: .title)
        try c.encode(notes, forKey: .notes)
        try c.encode(due, forKey: .due)
        try c.encode(dueType, forKey: .dueType)
        try c.encode(priority, forKey: .priority)
        try c.encode(priorityLabel, forKey: .priorityLabel)
        try c.encode(completed, forKey: .completed)
        try c.encode(completionDate, forKey: .completionDate)
        try c.encode(url, forKey: .url)
        try c.encode(creationDate, forKey: .creationDate)
        try c.encode(modificationDate, forKey: .modificationDate)
        try c.encode(hasAlarms, forKey: .hasAlarms)
        try c.encode(recurrence, forKey: .recurrence)
    }
}

/// EventKit priorities: 0 = none, 1–4 = high, 5 = medium, 6–9 = low.
/// The Reminders app writes 1 (high), 5 (medium) and 9 (low).
public enum Priority {
    public static func label(for value: Int) -> String {
        switch value {
        case 1...4: return "high"
        case 5: return "medium"
        case 6...9: return "low"
        default: return "none"
        }
    }
}

public enum RecurrenceSummary {
    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    public static func describe(_ rules: [RecurrenceInfo], codec: DateCodec) -> String? {
        guard !rules.isEmpty else { return nil }
        return rules.map { describe($0, codec: codec) }.joined(separator: "; ")
    }

    public static func describe(_ rule: RecurrenceInfo, codec: DateCodec) -> String {
        let unit: String
        switch rule.frequency {
        case .daily: unit = "day"
        case .weekly: unit = "week"
        case .monthly: unit = "month"
        case .yearly: unit = "year"
        }
        var text = rule.interval <= 1 ? "every \(unit)" : "every \(rule.interval) \(unit)s"
        if !rule.daysOfWeek.isEmpty {
            let names = rule.daysOfWeek.compactMap { (1...7).contains($0) ? weekdays[$0 - 1] : nil }
            text += " on " + names.joined(separator: ", ")
        }
        if !rule.daysOfMonth.isEmpty {
            text += " on day " + rule.daysOfMonth.map(String.init).joined(separator: ", ")
        }
        if !rule.monthsOfYear.isEmpty {
            text += " in month " + rule.monthsOfYear.map(String.init).joined(separator: ", ")
        }
        if let end = rule.endDate {
            text += " until " + codec.format(end)
        } else if let count = rule.occurrenceCount, count > 0 {
            text += ", \(count) times"
        }
        return text
    }
}
