import Foundation

/// The result of a tool call: a JSON document plus an error flag.
public struct ToolResult: Sendable, Equatable {
    public let isError: Bool
    /// UTF-8 JSON (sorted keys). For errors: `{"error":{"code":…,"message":…}}`.
    public let json: Data

    public var text: String { String(decoding: json, as: UTF8.self) }

    public init(isError: Bool, json: Data) {
        self.isError = isError
        self.json = json
    }

    public static func failure(_ error: ToolError) -> ToolResult {
        struct Body: Encodable {
            struct Inner: Encodable {
                let code: String
                let message: String
            }
            let error: Inner
        }
        let body = Body(error: .init(code: error.code.rawValue, message: error.message))
        let data = (try? ToolService.encoder.encode(body)) ?? Data("{}".utf8)
        return ToolResult(isError: true, json: data)
    }
}

/// Implements all tools on top of a `ReminderStore`, independent of MCP and EventKit.
public final class ToolService: Sendable {
    public let store: any ReminderStore
    public let codec: DateCodec

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    public init(store: any ReminderStore, codec: DateCodec = DateCodec()) {
        self.store = store
        self.codec = codec
    }

    /// Entry point used by the protocol layer. Never throws; every failure becomes an
    /// error result.
    public func call(name: String, arguments: [String: JSONValue], config: ServerConfig) async
        -> ToolResult
    {
        do {
            guard let tool = ToolName(rawValue: name) else {
                throw ToolError(.unknownTool, "Unknown tool '\(name)'.")
            }
            let policy = AccessPolicy(config: config)

            // Safety switches first: they apply even before touching the store.
            if tool == .deleteReminder {
                try policy.requireDeleteAllowed()
            } else if tool.isWrite {
                try policy.requireWritable(tool: name)
            }

            try await ensureAccess()
            await store.prepareForCall()

            let output: any Encodable
            switch tool {
            case .listLists: output = try await listLists(arguments, policy)
            case .listReminders: output = try await listReminders(arguments, policy)
            case .getReminder: output = try await getReminder(arguments, policy)
            case .createReminder: output = try await createReminder(arguments, policy)
            case .updateReminder: output = try await updateReminder(arguments, policy)
            case .setCompleted: output = try await setCompleted(arguments, policy)
            case .deleteReminder: output = try await deleteReminder(arguments, policy)
            }
            return ToolResult(isError: false, json: try Self.encoder.encode(output))
        } catch let error as ToolError {
            return .failure(error)
        } catch {
            return .failure(ToolError(.storeError, "Reminders store error: \(error.localizedDescription)"))
        }
    }

    // MARK: Authorization

    private func ensureAccess() async throws {
        var status = await store.authorizationStatus()
        if status == .notDetermined {
            status = await store.requestAccess()
        }
        guard status.allowsReading else {
            throw ToolError.accessDenied(status: status)
        }
    }

    // MARK: Tools

    struct ListListsOutput: Encodable {
        let lists: [ListOutput]
        let allowlistActive: Bool
        enum CodingKeys: String, CodingKey {
            case lists
            case allowlistActive = "allowlist_active"
        }
    }

    func listLists(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ListListsOutput {
        _ = try Arguments(raw, allowed: [])
        let lists = policy.visibleLists(try await store.lists())
            .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
        var open: [String: Int] = [:]
        var done: [String: Int] = [:]
        if !lists.isEmpty {
            for reminder in try await store.reminders(status: .all, listIds: lists.map(\.id)) {
                if reminder.completed {
                    done[reminder.listId, default: 0] += 1
                } else {
                    open[reminder.listId, default: 0] += 1
                }
            }
        }
        return ListListsOutput(
            lists: lists.map { ListOutput($0, openCount: open[$0.id] ?? 0, completedCount: done[$0.id] ?? 0) },
            allowlistActive: policy.config.hasListRestriction)
    }

    struct ListRemindersOutput: Encodable {
        let count: Int
        let truncated: Bool
        let reminders: [ReminderOutput]
    }

    func listReminders(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws
        -> ListRemindersOutput
    {
        let args = try Arguments(
            raw, allowed: ["list", "status", "due_before", "due_after", "search", "limit"])

        let statusText = try args.string("status") ?? "open"
        guard let status = ReminderStatusFilter(rawValue: statusText) else {
            throw ToolError(.invalidArgument, "'status' must be one of: open, completed, all.")
        }
        let limit = try args.integer("limit", range: 1...ToolCatalog.maxLimit) ?? ToolCatalog.defaultLimit
        let before = try args.string("due_before").map { try codec.parse($0) }.flatMap { codec.instant(of: $0) }
        let after = try args.string("due_after").map { try codec.parse($0) }.flatMap { codec.instant(of: $0) }
        let search = try args.string("search")?.trimmingCharacters(in: .whitespacesAndNewlines)

        let allLists = try await store.lists()
        let lists: [ListRecord]
        if let reference = try args.string("list") {
            lists = [try policy.resolveList(reference, in: allLists)]
        } else {
            lists = policy.visibleLists(allLists)
        }
        guard !lists.isEmpty else {
            return ListRemindersOutput(count: 0, truncated: false, reminders: [])
        }

        var reminders = try await store.reminders(status: status, listIds: lists.map(\.id))
            .filter { policy.isVisible($0) }

        if before != nil || after != nil {
            reminders = reminders.filter { reminder in
                guard let due = reminder.due, let instant = codec.instant(of: due) else { return false }
                if let after, instant < after { return false }
                if let before, instant >= before { return false }
                return true
            }
        }
        if let search, !search.isEmpty {
            reminders = reminders.filter {
                $0.title.localizedCaseInsensitiveContains(search)
                    || ($0.notes?.localizedCaseInsensitiveContains(search) ?? false)
            }
        }

        reminders.sort(by: sortOrder(for: status))
        let truncated = reminders.count > limit
        let page = reminders.prefix(limit).map { ReminderOutput($0, codec: codec) }
        return ListRemindersOutput(count: page.count, truncated: truncated, reminders: Array(page))
    }

    private func sortOrder(for status: ReminderStatusFilter) -> (ReminderRecord, ReminderRecord) -> Bool {
        let codec = self.codec
        func dueKey(_ r: ReminderRecord) -> Date { r.due.flatMap { codec.instant(of: $0) } ?? .distantFuture }
        func created(_ r: ReminderRecord) -> Date { r.creationDate ?? .distantPast }
        if status == .completed {
            return { a, b in
                let ca = a.completionDate ?? .distantPast
                let cb = b.completionDate ?? .distantPast
                return ca != cb ? ca > cb : a.id < b.id
            }
        }
        return { a, b in
            let da = dueKey(a)
            let db = dueKey(b)
            if da != db { return da < db }
            if created(a) != created(b) { return created(a) < created(b) }
            return a.id < b.id
        }
    }

    struct ReminderEnvelope: Encodable {
        let reminder: ReminderOutput
    }

    func getReminder(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ReminderEnvelope {
        let args = try Arguments(raw, allowed: ["id"])
        let reminder = try await findReminder(try args.requiredString("id"), policy)
        return ReminderEnvelope(reminder: ReminderOutput(reminder, codec: codec))
    }

    func createReminder(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ReminderEnvelope {
        let args = try Arguments(raw, allowed: ["list", "title", "notes", "due", "priority", "url"])
        let list = try policy.resolveList(try args.requiredString("list"), in: try await store.lists())
        try requireModifiable(list)
        let title = try validatedTitle(try args.requiredString("title"))
        let draft = ReminderDraft(
            listId: list.id,
            title: title,
            notes: try args.string("notes"),
            due: try args.string("due").map { try codec.parse($0) },
            priority: try args.integer("priority", range: 0...9),
            url: try args.string("url").map { try validatedURL($0) })
        let saved = try await store.create(draft)
        return ReminderEnvelope(reminder: ReminderOutput(saved, codec: codec))
    }

    func updateReminder(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ReminderEnvelope {
        let args = try Arguments(raw, allowed: ["id", "title", "notes", "due", "priority", "url", "list"])
        let existing = try await findReminder(try args.requiredString("id"), policy)

        var patch = ReminderPatch()
        if let title = try args.string("title") {
            patch.title = try validatedTitle(title)
        }
        switch try args.nullableString("notes") {
        case .absent: break
        case .null: patch.notes = .clear
        case .value(let notes): patch.notes = notes.isEmpty ? .clear : .set(notes)
        }
        switch try args.nullableString("due") {
        case .absent: break
        case .null: patch.due = .clear
        case .value(let due): patch.due = .set(try codec.parse(due))
        }
        switch try args.nullableString("url") {
        case .absent: break
        case .null: patch.url = .clear
        case .value(let url): patch.url = .set(try validatedURL(url))
        }
        patch.priority = try args.integer("priority", range: 0...9)

        let lists = try await store.lists()
        if let current = lists.first(where: { $0.id == existing.listId }) {
            try requireModifiable(current)
        }
        if let reference = try args.string("list") {
            let target = try policy.resolveList(reference, in: lists)
            try requireModifiable(target)
            if target.id != existing.listId { patch.listId = target.id }
        }

        guard !patch.isEmpty else {
            if raw.keys.contains("list") {
                // Moving to the list it is already in: nothing to do.
                return ReminderEnvelope(reminder: ReminderOutput(existing, codec: codec))
            }
            throw ToolError(.invalidArgument, "Nothing to update: pass at least one field besides 'id'.")
        }
        let saved = try await store.update(id: existing.id, patch: patch)
        return ReminderEnvelope(reminder: ReminderOutput(saved, codec: codec))
    }

    func setCompleted(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ReminderEnvelope {
        let args = try Arguments(raw, allowed: ["id", "completed"])
        let completed = try args.requiredBool("completed")
        let existing = try await findReminder(try args.requiredString("id"), policy)
        if let list = try await store.lists().first(where: { $0.id == existing.listId }) {
            try requireModifiable(list)
        }
        let saved = try await store.setCompleted(id: existing.id, completed: completed)
        return ReminderEnvelope(reminder: ReminderOutput(saved, codec: codec))
    }

    struct DeleteOutput: Encodable {
        let deleted: Bool
        let id: String
        let title: String
    }

    func deleteReminder(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> DeleteOutput {
        let args = try Arguments(raw, allowed: ["id", "confirm_title"])
        let confirmation = try args.requiredString("confirm_title")
        let existing = try await findReminder(try args.requiredString("id"), policy)
        guard confirmation == existing.title else {
            throw ToolError(
                .confirmationMismatch,
                "confirm_title does not exactly match the reminder's title; nothing was deleted. "
                    + "Call get_reminder to read the exact title.")
        }
        if let list = try await store.lists().first(where: { $0.id == existing.listId }) {
            try requireModifiable(list)
        }
        try await store.delete(id: existing.id)
        return DeleteOutput(deleted: true, id: existing.id, title: existing.title)
    }

    // MARK: Helpers

    /// Looks a reminder up by calendarItemIdentifier, falling back to the external
    /// identifier. Reminders outside the allowlist are reported as not found.
    func findReminder(_ rawId: String, _ policy: AccessPolicy) async throws -> ReminderRecord {
        let id = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw ToolError(.invalidArgument, "'id' must not be empty.") }

        if let reminder = try await store.reminder(id: id), policy.isVisible(reminder) {
            return reminder
        }
        let matches = try await store.reminders(externalId: id).filter { policy.isVisible($0) }
        if matches.count == 1 { return matches[0] }
        if matches.count > 1 {
            throw ToolError(
                .invalidArgument,
                "The external id '\(id)' matches \(matches.count) reminders; use the id field instead: "
                    + matches.map(\.id).joined(separator: ", "))
        }
        throw ToolError(
            .notFound,
            "No reminder with id '\(id)' in an accessible list. Ids can change after a full iCloud "
                + "sync; list the reminders again to get the current id.")
    }

    private func requireModifiable(_ list: ListRecord) throws {
        if !list.allowsModifications {
            throw ToolError(.listNotWritable, "The list '\(list.title)' does not allow changes.")
        }
    }

    private func validatedTitle(_ title: String) throws -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolError(.invalidArgument, "'title' must not be empty.") }
        return trimmed
    }

    static let blockedURLSchemes: Set<String> = ["file", "javascript", "vbscript", "data", "applescript"]

    private func validatedURL(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else {
            throw ToolError(.invalidArgument, "'url' must be an absolute URL such as https://example.com.")
        }
        // A reminder's URL is opened with one click in Reminders. Refuse schemes that run code
        // or point into the local file system, so a manipulated model cannot plant them.
        if Self.blockedURLSchemes.contains(scheme.lowercased()) {
            throw ToolError(
                .invalidArgument,
                "'url' with the scheme '\(scheme)' is not allowed; use a web address or an app link.")
        }
        return trimmed
    }
}

/// Anything that can execute a tool call: the in-process `ToolService`, or the XPC client
/// that forwards calls to the background agent.
public protocol ToolBackend: Sendable {
    func call(name: String, arguments: [String: JSONValue], environment: EnvironmentConfig) async
        -> ToolResult
}
