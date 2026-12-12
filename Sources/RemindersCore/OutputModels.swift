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
    /// `null` unless list_lists was called with include_completed_counts.
    public let completedCount: Int?
    /// Whether MCP clients may change this list: the list allows changes, and neither the
    /// server nor this list is set to read-only.
    public let writable: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, source
        case allowsModifications = "allows_modifications"
        case openCount = "open_count"
        case completedCount = "completed_count"
        case writable
    }

    public init(_ list: ListRecord, openCount: Int, completedCount: Int?, writable: Bool? = nil) {
        id = list.id
        title = list.title
        source = Source(title: list.sourceTitle, type: list.sourceType)
        allowsModifications = list.allowsModifications
        self.openCount = openCount
        self.completedCount = completedCount
        self.writable = writable ?? list.allowsModifications
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(source, forKey: .source)
        try c.encode(allowsModifications, forKey: .allowsModifications)
        try c.encode(openCount, forKey: .openCount)
        try c.encode(completedCount, forKey: .completedCount)
        try c.encode(writable, forKey: .writable)
    }
}

/// The short reminder shape that list_reminders returns with `compact: true`: enough for an
/// overview at a fraction of the tokens. Use get_reminder for every field.
public struct CompactReminderOutput: Encodable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let list: String
    public let due: String?
    public let priority: Int
    public let completed: Bool
    public let repeats: Bool

    public init(_ r: ReminderRecord, codec: DateCodec) {
        id = r.id
        title = r.title
        list = r.listTitle
        due = r.due.map { codec.format($0) }
        priority = r.priority
        completed = r.completed
        repeats = !r.recurrence.isEmpty
    }

    enum CodingKeys: String, CodingKey { case id, title, list, due, priority, completed, repeats }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(list, forKey: .list)
        try c.encode(due, forKey: .due)
        try c.encode(priority, forKey: .priority)
        try c.encode(completed, forKey: .completed)
        try c.encode(repeats, forKey: .repeats)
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
    public let alarms: [AlarmOutput]
    /// Minutes between the alert and a due time, when there is exactly one time alarm at or
    /// before it. `null` otherwise.
    public let alertMinutesBefore: Int?
    public let recurrence: String?
    public let recurrenceRule: RecurrenceOutput?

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
        case alarms
        case alertMinutesBefore = "alert_minutes_before"
        case recurrence
        case recurrenceRule = "recurrence_rule"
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
        alarms = r.alarms.map { AlarmOutput($0, codec: codec) }
        alertMinutesBefore = Self.alertMinutes(due: r.due, alarms: r.alarms)
        recurrence = RecurrenceSummary.describe(r.recurrence, codec: codec)
        recurrenceRule = r.recurrence.first.map { RecurrenceOutput($0, codec: codec) }
    }

    static func alertMinutes(due: DueDate?, alarms: [AlarmInfo]) -> Int? {
        guard case .dateTime(let dueDate)? = due else { return nil }
        let timeAlarms = alarms.filter(\.isTimeBased)
        guard timeAlarms.count == 1 else { return nil }
        let seconds: TimeInterval
        switch timeAlarms[0].kind {
        case .absolute(let date): seconds = dueDate.timeIntervalSince(date)
        case .relative(let offset): seconds = -offset
        case .location: return nil
        }
        guard seconds >= 0 else { return nil }
        return Int((seconds / 60).rounded())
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
        try c.encode(alarms, forKey: .alarms)
        try c.encode(alertMinutesBefore, forKey: .alertMinutesBefore)
        try c.encode(recurrence, forKey: .recurrence)
        try c.encode(recurrenceRule, forKey: .recurrenceRule)
    }
}

/// One alarm: `{"type":"time","date":…}`, `{"type":"relative","offset_minutes":-30}` or
/// `{"type":"location","title":…,"proximity":"enter"|"leave"|"none"}`. Keys that don't apply
/// to a type are `null`.
public struct AlarmOutput: Encodable, Equatable, Sendable {
    public let type: String
    public let date: String?
    public let offsetMinutes: Int?
    public let title: String?
    public let proximity: String?

    enum CodingKeys: String, CodingKey {
        case type, date
        case offsetMinutes = "offset_minutes"
        case title, proximity
    }

    public init(_ alarm: AlarmInfo, codec: DateCodec) {
        switch alarm.kind {
        case .absolute(let d):
            type = "time"; date = codec.format(d); offsetMinutes = nil; title = nil; proximity = nil
        case .relative(let offset):
            type = "relative"; date = nil; offsetMinutes = Int((offset / 60).rounded()); title = nil; proximity = nil
        case .location(let t, let p):
            type = "location"; date = nil; offsetMinutes = nil; title = t; proximity = p
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encode(date, forKey: .date)
        try c.encode(offsetMinutes, forKey: .offsetMinutes)
        try c.encode(title, forKey: .title)
        try c.encode(proximity, forKey: .proximity)
    }
}

/// Structured form of a recurrence rule, in the same shape that `create_reminder` and
/// `update_reminder` accept (plus `months_of_year`, which is read-only).
public struct RecurrenceOutput: Encodable, Equatable, Sendable {
    public let frequency: String
    public let interval: Int
    public let daysOfWeek: [String]
    public let daysOfMonth: [Int]
    public let monthsOfYear: [Int]
    public let endDate: String?
    public let occurrenceCount: Int?

    enum CodingKeys: String, CodingKey {
        case frequency, interval
        case daysOfWeek = "days_of_week"
        case daysOfMonth = "days_of_month"
        case monthsOfYear = "months_of_year"
        case endDate = "end_date"
        case occurrenceCount = "occurrence_count"
    }

    public init(_ rule: RecurrenceInfo, codec: DateCodec) {
        frequency = rule.frequency.rawValue
        interval = rule.interval
        daysOfWeek = rule.daysOfWeek.compactMap { Weekday.name(for: $0) }
        daysOfMonth = rule.daysOfMonth
        monthsOfYear = rule.monthsOfYear
        endDate = rule.endDate.map { codec.format($0) }
        occurrenceCount = rule.occurrenceCount
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(frequency, forKey: .frequency)
        try c.encode(interval, forKey: .interval)
        try c.encode(daysOfWeek, forKey: .daysOfWeek)
        try c.encode(daysOfMonth, forKey: .daysOfMonth)
        try c.encode(monthsOfYear, forKey: .monthsOfYear)
        try c.encode(endDate, forKey: .endDate)
        try c.encode(occurrenceCount, forKey: .occurrenceCount)
    }
}

/// Weekday names used in tool input and output. EventKit numbering: 1 = Sunday … 7 = Saturday.
public enum Weekday {
    public static let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    public static func name(for number: Int) -> String? {
        (1...7).contains(number) ? names[number - 1] : nil
    }

    public static func number(for name: String) -> Int? {
        names.firstIndex(of: name.lowercased()).map { $0 + 1 }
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
