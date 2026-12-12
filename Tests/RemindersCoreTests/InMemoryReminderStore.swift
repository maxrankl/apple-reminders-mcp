import Foundation

@testable import RemindersCore

/// In-memory fake of the EventKit store used by the unit tests.
actor InMemoryReminderStore: ReminderStore {
    var status: AuthorizationState
    var statusAfterRequest: AuthorizationState
    var listRecords: [ListRecord]
    var items: [String: ReminderRecord] = [:]
    var prepareCount = 0
    var requestCount = 0
    private var nextId = 1

    init(
        status: AuthorizationState = .fullAccess, statusAfterRequest: AuthorizationState = .fullAccess,
        lists: [ListRecord] = InMemoryReminderStore.defaultLists
    ) {
        self.status = status
        self.statusAfterRequest = statusAfterRequest
        self.listRecords = lists
    }

    static let defaultLists = [
        ListRecord(id: "L-thesis", title: "Masterarbeit", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true),
        ListRecord(id: "L-private", title: "Private", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true),
        ListRecord(id: "L-test", title: "MCP-Test", sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true),
        ListRecord(id: "L-shared", title: "Shared", sourceTitle: "Exchange", sourceType: "exchange", allowsModifications: false),
    ]

    func seed(_ record: ReminderRecord) {
        items[record.id] = record
    }

    func authorizationStatus() async -> AuthorizationState { status }

    func requestAccess() async -> AuthorizationState {
        requestCount += 1
        status = statusAfterRequest
        return status
    }

    func prepareForCall() async { prepareCount += 1 }

    func lists() async throws -> [ListRecord] { listRecords }

    func reminders(status: ReminderStatusFilter, listIds: [String]) async throws -> [ReminderRecord] {
        items.values.filter { r in
            guard listIds.contains(r.listId) else { return false }
            switch status {
            case .open: return !r.completed
            case .completed: return r.completed
            case .all: return true
            }
        }
    }

    func reminder(id: String) async throws -> ReminderRecord? { items[id] }

    func reminders(externalId: String) async throws -> [ReminderRecord] {
        items.values.filter { $0.externalId == externalId }
    }

    func create(_ draft: ReminderDraft) async throws -> ReminderRecord {
        let list = listRecords.first { $0.id == draft.listId }!
        let id = "R\(nextId)"
        nextId += 1
        let record = ReminderRecord(
            id: id, externalId: "X-\(id)", listId: list.id, listTitle: list.title, title: draft.title,
            notes: draft.notes, due: draft.due, priority: draft.priority ?? 0, url: draft.url,
            creationDate: Date(timeIntervalSince1970: 1_800_000_000), modificationDate: Date(timeIntervalSince1970: 1_800_000_000))
        items[id] = record
        return record
    }

    func update(id: String, patch: ReminderPatch) async throws -> ReminderRecord {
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
        if let listId = patch.listId, let list = listRecords.first(where: { $0.id == listId }) {
            r.listId = list.id
            r.listTitle = list.title
        }
        items[id] = r
        return r
    }

    func setCompleted(id: String, completed: Bool) async throws -> ReminderRecord {
        guard var r = items[id] else { throw ToolError(.notFound, "gone") }
        r.completed = completed
        r.completionDate = completed ? Date(timeIntervalSince1970: 1_800_000_100) : nil
        items[id] = r
        return r
    }

    func delete(id: String) async throws {
        items[id] = nil
    }
}
