import Foundation

/// In-memory store. Used by the unit tests and by `reminders-mcp --demo`, which serves the
/// MCP protocol with sample data and no access to the real Reminders database (handy for the
/// MCP Inspector, and on Linux).
public actor InMemoryReminderStore: ReminderStore {
    var status: AuthorizationState
    var statusAfterRequest: AuthorizationState
    var listRecords: [ListRecord]
    var items: [String: ReminderRecord] = [:]
    var prepareCount = 0
    var requestCount = 0
    private var nextId = 1

    public init(
        status: AuthorizationState = .fullAccess, statusAfterRequest: AuthorizationState = .fullAccess,
        lists: [ListRecord] = InMemoryReminderStore.defaultLists
    ) {
        self.status = status
        self.statusAfterRequest = statusAfterRequest
        self.listRecords = lists
    }

    public static let defaultLists = [
        ListRecord(id: "L-thesis", title: "Masterarbeit", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true),
        ListRecord(id: "L-private", title: "Private", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true),
        ListRecord(id: "L-test", title: "MCP-Test", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true),
        ListRecord(id: "L-shared", title: "Shared", sourceTitle: "Exchange", sourceType: "exchange", allowsModifications: false),
    ]

    public func seed(_ record: ReminderRecord) {
        items[record.id] = record
    }

    public func authorizationStatus() async -> AuthorizationState { status }

    public func requestAccess() async -> AuthorizationState {
        requestCount += 1
        status = statusAfterRequest
        return status
    }

    public func prepareForCall() async { prepareCount += 1 }

    public func lists() async throws -> [ListRecord] { listRecords }

    public func reminders(status: ReminderStatusFilter, listIds: [String]) async throws -> [ReminderRecord] {
        fetches[status, default: 0] += 1
        return items.values.filter { r in
            guard listIds.contains(r.listId) else { return false }
            switch status {
            case .open: return !r.completed
            case .completed: return r.completed
            case .all: return true
            }
        }
    }

    /// Number of fetches per status, for tests (e.g. that counts skip completed history).
    var fetches: [ReminderStatusFilter: Int] = [:]
    var completedRangeFetches = 0

    public func completedReminders(listIds: [String], from: Date?, to: Date?) async throws -> [ReminderRecord] {
        completedRangeFetches += 1
        return items.values.filter { r in
            guard listIds.contains(r.listId), r.completed, let done = r.completionDate else { return false }
            if let from, done < from { return false }
            if let to, done >= to { return false }
            return true
        }
    }

    public func reminder(id: String) async throws -> ReminderRecord? { items[id] }

    public func reminders(externalId: String) async throws -> [ReminderRecord] {
        items.values.filter { $0.externalId == externalId }
    }

    public func create(_ draft: ReminderDraft) async throws -> ReminderRecord {
        guard let list = listRecords.first(where: { $0.id == draft.listId }) else {
            throw ToolError(.notFound, "The list no longer exists.")
        }
        let id = "R\(nextId)"
        nextId += 1
        let record = ReminderRecord(
            id: id, externalId: "X-\(id)", listId: list.id, listTitle: list.title, title: draft.title,
            notes: draft.notes, due: draft.due, priority: draft.priority ?? 0, url: draft.url,
            creationDate: Date(timeIntervalSince1970: 1_800_000_000), modificationDate: Date(timeIntervalSince1970: 1_800_000_000),
            alarms: draft.alarmDates.map { AlarmInfo(.absolute($0)) },
            recurrence: draft.recurrence.map { [$0] } ?? [])
        items[id] = record
        return record
    }

    /// Number of batch calls, for tests.
    var batchCount = 0
    /// When set, a batch fails on this title after validating, to test that nothing is saved.
    var failBatchOnTitle: String?

    public func setFailBatchOnTitle(_ title: String?) { failBatchOnTitle = title }

    public func create(_ drafts: [ReminderDraft]) async throws -> [ReminderRecord] {
        batchCount += 1
        let snapshot = (items, nextId)
        var saved: [ReminderRecord] = []
        do {
            for draft in drafts {
                if draft.title == failBatchOnTitle { throw ToolError(.storeError, "simulated failure") }
                saved.append(try await create(draft))
            }
        } catch {
            (items, nextId) = snapshot  // all or nothing, like the EventKit commit
            throw error
        }
        return saved
    }

    public func update(id: String, patch: ReminderPatch) async throws -> ReminderRecord {
        guard var r = items[id] else { throw ToolError(.notFound, "gone") }
        if let title = patch.title { r.title = title }
        switch patch.notes {
        case .unchanged: break
        case .clear: r.notes = nil
        case .set(let v): r.notes = v
        }
        switch patch.due {
        case .unchanged: break
        case .clear: r.due = nil
        case .set(let v): r.due = v
        }
        switch patch.url {
        case .unchanged: break
        case .clear: r.url = nil
        case .set(let v): r.url = v
        }
        if let p = patch.priority { r.priority = p }
        switch patch.alarmDates {
        case .unchanged: break
        case .clear: r.alarms.removeAll { $0.isTimeBased }
        case .set(let dates):
            r.alarms.removeAll { $0.isTimeBased }
            r.alarms += dates.map { AlarmInfo(.absolute($0)) }
        }
        r.hasAlarms = !r.alarms.isEmpty
        switch patch.recurrence {
        case .unchanged: break
        case .clear: r.recurrence = []
        case .set(let rule): r.recurrence = [rule]
        }
        if let listId = patch.listId, let list = listRecords.first(where: { $0.id == listId }) {
            r.listId = list.id
            r.listTitle = list.title
        }
        items[id] = r
        return r
    }

    public func setCompleted(id: String, completed: Bool) async throws -> ReminderRecord {
        guard var r = items[id] else { throw ToolError(.notFound, "gone") }
        r.completed = completed
        r.completionDate = completed ? Date(timeIntervalSince1970: 1_800_000_100) : nil
        items[id] = r
        return r
    }

    public func setCompleted(ids: [String], completed: Bool) async throws -> [ReminderRecord] {
        batchCount += 1
        let snapshot = items
        do {
            var saved: [ReminderRecord] = []
            for id in ids { saved.append(try await setCompleted(id: id, completed: completed)) }
            return saved
        } catch {
            items = snapshot
            throw error
        }
    }

    public func delete(id: String) async throws {
        items[id] = nil
    }

    /// A store with a few sample reminders for `--demo`.
    public static func demo() async -> InMemoryReminderStore {
        var lists = defaultLists
        lists[0] = ListRecord(id: "L-work", title: "Work", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true)
        let store = InMemoryReminderStore(lists: lists)
        let codec = DateCodec()
        let today = codec.components(of: Date())
        await store.seed(ReminderRecord(
            id: "demo-1", externalId: "demo-ext-1", listId: "L-work", listTitle: "Work",
            title: "Draft project proposal", notes: "Sample data from --demo",
            due: .date(year: today.year ?? 2027, month: today.month ?? 1, day: today.day ?? 1), priority: 1))
        await store.seed(ReminderRecord(
            id: "demo-2", externalId: "demo-ext-2", listId: "L-work", listTitle: "Work",
            title: "Email the team", due: .dateTime(Date().addingTimeInterval(7200)), priority: 5,
            alarms: [AlarmInfo(.absolute(Date().addingTimeInterval(7200 - 900)))],
            recurrence: [RecurrenceInfo(frequency: .weekly, daysOfWeek: [2])]))
        await store.seed(ReminderRecord(
            id: "demo-3", externalId: "demo-ext-3", listId: "L-private", listTitle: "Private",
            title: "Buy milk", completed: true, completionDate: Date().addingTimeInterval(-3600)))
        return store
    }
}
