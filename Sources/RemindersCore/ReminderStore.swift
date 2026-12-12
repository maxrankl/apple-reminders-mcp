import Foundation

/// A Reminders list (an `EKCalendar` that holds reminders).
public struct ListRecord: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var sourceTitle: String
    public var sourceType: String
    public var allowsModifications: Bool

    public init(
        id: String, title: String, sourceTitle: String, sourceType: String,
        allowsModifications: Bool
    ) {
        self.id = id
        self.title = title
        self.sourceTitle = sourceTitle
        self.sourceType = sourceType
        self.allowsModifications = allowsModifications
    }
}

/// Platform-independent description of one `EKRecurrenceRule`.
public struct RecurrenceInfo: Sendable, Equatable {
    public enum Frequency: String, Sendable { case daily, weekly, monthly, yearly }
    public var frequency: Frequency
    public var interval: Int
    /// 1 = Sunday … 7 = Saturday (EventKit's `EKWeekday` numbering).
    public var daysOfWeek: [Int]
    public var daysOfMonth: [Int]
    public var monthsOfYear: [Int]
    public var endDate: Date?
    public var occurrenceCount: Int?

    public init(
        frequency: Frequency, interval: Int = 1, daysOfWeek: [Int] = [], daysOfMonth: [Int] = [],
        monthsOfYear: [Int] = [], endDate: Date? = nil, occurrenceCount: Int? = nil
    ) {
        self.frequency = frequency
        self.interval = interval
        self.daysOfWeek = daysOfWeek
        self.daysOfMonth = daysOfMonth
        self.monthsOfYear = monthsOfYear
        self.endDate = endDate
        self.occurrenceCount = occurrenceCount
    }
}

/// Platform-independent description of one `EKAlarm`.
public struct AlarmInfo: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Fires at a fixed point in time (`EKAlarm.absoluteDate`).
        case absolute(Date)
        /// Fires relative to the due date, in seconds (negative = before).
        case relative(TimeInterval)
        /// Fires when arriving at or leaving a place.
        case location(title: String?, proximity: String)
    }

    public var kind: Kind

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public var isTimeBased: Bool {
        if case .location = kind { return false }
        return true
    }
}

/// A snapshot of an `EKReminder`, copied out of EventKit so it can cross threads.
public struct ReminderRecord: Sendable, Equatable {
    public var id: String
    public var externalId: String?
    public var listId: String
    public var listTitle: String
    public var title: String
    public var notes: String?
    public var due: DueDate?
    public var priority: Int
    public var completed: Bool
    public var completionDate: Date?
    public var url: String?
    public var creationDate: Date?
    public var modificationDate: Date?
    public var hasAlarms: Bool
    public var alarms: [AlarmInfo]
    public var recurrence: [RecurrenceInfo]

    public init(
        id: String, externalId: String? = nil, listId: String, listTitle: String, title: String,
        notes: String? = nil, due: DueDate? = nil, priority: Int = 0, completed: Bool = false,
        completionDate: Date? = nil, url: String? = nil, creationDate: Date? = nil,
        modificationDate: Date? = nil, hasAlarms: Bool = false, alarms: [AlarmInfo] = [],
        recurrence: [RecurrenceInfo] = []
    ) {
        self.id = id
        self.externalId = externalId
        self.listId = listId
        self.listTitle = listTitle
        self.title = title
        self.notes = notes
        self.due = due
        self.priority = priority
        self.completed = completed
        self.completionDate = completionDate
        self.url = url
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.hasAlarms = hasAlarms || !alarms.isEmpty
        self.alarms = alarms
        self.recurrence = recurrence
    }
}

public enum ReminderStatusFilter: String, Sendable, CaseIterable {
    case open, completed, all
}

/// A field in an update: leave unchanged, set to a value, or clear (JSON `null`).
public enum FieldUpdate<Value: Sendable & Equatable>: Sendable, Equatable {
    case unchanged
    case set(Value)
    case clear
}

public struct ReminderDraft: Sendable, Equatable {
    public var listId: String
    public var title: String
    public var notes: String?
    public var due: DueDate?
    public var priority: Int?
    public var url: String?
    /// Time alarms to add (absolute dates).
    public var alarmDates: [Date]
    public var recurrence: RecurrenceInfo?

    public init(
        listId: String, title: String, notes: String? = nil, due: DueDate? = nil,
        priority: Int? = nil, url: String? = nil, alarmDates: [Date] = [],
        recurrence: RecurrenceInfo? = nil
    ) {
        self.listId = listId
        self.title = title
        self.notes = notes
        self.due = due
        self.priority = priority
        self.url = url
        self.alarmDates = alarmDates
        self.recurrence = recurrence
    }
}

public struct ReminderPatch: Sendable, Equatable {
    public var title: String?
    public var notes: FieldUpdate<String> = .unchanged
    public var due: FieldUpdate<DueDate> = .unchanged
    public var priority: Int?
    public var url: FieldUpdate<String> = .unchanged
    /// Move to another list.
    public var listId: String?
    /// Replaces every time-based alarm (location alarms are kept). `.clear` removes them.
    public var alarmDates: FieldUpdate<[Date]> = .unchanged
    public var recurrence: FieldUpdate<RecurrenceInfo> = .unchanged

    public init(
        title: String? = nil, notes: FieldUpdate<String> = .unchanged,
        due: FieldUpdate<DueDate> = .unchanged, priority: Int? = nil,
        url: FieldUpdate<String> = .unchanged, listId: String? = nil,
        alarmDates: FieldUpdate<[Date]> = .unchanged, recurrence: FieldUpdate<RecurrenceInfo> = .unchanged
    ) {
        self.title = title
        self.notes = notes
        self.due = due
        self.priority = priority
        self.url = url
        self.listId = listId
        self.alarmDates = alarmDates
        self.recurrence = recurrence
    }

    public var isEmpty: Bool {
        title == nil && notes == .unchanged && due == .unchanged && priority == nil
            && url == .unchanged && listId == nil && alarmDates == .unchanged
            && recurrence == .unchanged
    }
}

/// The storage abstraction. The production implementation wraps EventKit
/// (`RemindersEventKit.EventKitReminderStore`); tests use an in-memory fake.
///
/// Implementations must re-read objects from the underlying store after every write and
/// must make external edits (iPhone, iCloud) visible on the next call.
public protocol ReminderStore: Sendable {
    func authorizationStatus() async -> AuthorizationState
    /// Requests access if it has not been decided yet. Returns the resulting state.
    func requestAccess() async -> AuthorizationState
    /// Called before every tool call (refresh sources / drop stale caches).
    func prepareForCall() async

    func lists() async throws -> [ListRecord]
    func reminders(status: ReminderStatusFilter, listIds: [String]) async throws -> [ReminderRecord]
    /// Completed reminders whose completion date lies in `[from, to)`; `nil` = unbounded.
    /// Lets EventKit filter by date instead of loading the whole completed history.
    func completedReminders(listIds: [String], from: Date?, to: Date?) async throws -> [ReminderRecord]
    func reminder(id: String) async throws -> ReminderRecord?
    func reminders(externalId: String) async throws -> [ReminderRecord]

    func create(_ draft: ReminderDraft) async throws -> ReminderRecord
    /// Creates several reminders in one transaction: either all are saved or none.
    func create(_ drafts: [ReminderDraft]) async throws -> [ReminderRecord]
    func update(id: String, patch: ReminderPatch) async throws -> ReminderRecord
    func setCompleted(id: String, completed: Bool) async throws -> ReminderRecord
    /// Completes or reopens several reminders in one transaction: all or none.
    func setCompleted(ids: [String], completed: Bool) async throws -> [ReminderRecord]
    func delete(id: String) async throws
}
