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
    /// The current time; injectable for tests.
    public let clock: @Sendable () -> Date

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    public init(
        store: any ReminderStore, codec: DateCodec = DateCodec(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.codec = codec
        self.clock = clock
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
            case .createReminders: output = try await createReminders(arguments, policy)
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
        /// The Mac's current local time, so the model can resolve "today" or "tomorrow".
        let now: String
        let timeZone: String
        enum CodingKeys: String, CodingKey {
            case lists
            case allowlistActive = "allowlist_active"
            case now
            case timeZone = "time_zone"
        }
    }

    func listLists(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ListListsOutput {
        let args = try Arguments(raw, allowed: ["include_completed_counts"])
        let withCompleted = try args.bool("include_completed_counts") ?? false
        let lists = policy.visibleLists(try await store.lists())
            .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
        var open: [String: Int] = [:]
        var done: [String: Int] = [:]
        if !lists.isEmpty {
            // Loading the completed history can be slow in large libraries, so it is opt-in.
            for reminder in try await store.reminders(status: withCompleted ? .all : .open, listIds: lists.map(\.id)) {
                if reminder.completed {
                    done[reminder.listId, default: 0] += 1
                } else {
                    open[reminder.listId, default: 0] += 1
                }
            }
        }
        return ListListsOutput(
            lists: lists.map {
                ListOutput(
                    $0, openCount: open[$0.id] ?? 0, completedCount: withCompleted ? done[$0.id] ?? 0 : nil,
                    writable: $0.allowsModifications && !policy.isReadOnly($0))
            },
            allowlistActive: policy.config.hasListRestriction,
            now: codec.format(clock()),
            timeZone: codec.timeZone.identifier)
    }

    struct ListRemindersOutput<Item: Encodable>: Encodable {
        let count: Int
        let truncated: Bool
        let reminders: [Item]
    }

    func listReminders(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> any Encodable {
        let args = try Arguments(
            raw,
            allowed: [
                "list", "status", "due_before", "due_after", "completed_after", "completed_before", "search",
                "limit", "compact",
            ])

        let completedAfter = try args.string("completed_after").map { try codec.parse($0) }.flatMap { codec.instant(of: $0) }
        let completedBefore = try args.string("completed_before").map { try codec.parse($0) }.flatMap { codec.instant(of: $0) }
        let byCompletion = completedAfter != nil || completedBefore != nil
        let statusText = try args.string("status") ?? (byCompletion ? "completed" : "open")
        guard let status = ReminderStatusFilter(rawValue: statusText) else {
            throw ToolError(.invalidArgument, "'status' must be one of: open, completed, all.")
        }
        if byCompletion && status == .open {
            throw ToolError(
                .invalidArgument,
                "completed_after and completed_before only match completed reminders; use status 'completed'.")
        }
        let compact = try args.bool("compact") ?? false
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
            return ListRemindersOutput<ReminderOutput>(count: 0, truncated: false, reminders: [])
        }

        var reminders: [ReminderRecord]
        if byCompletion {
            reminders = try await store.completedReminders(
                listIds: lists.map(\.id), from: completedAfter, to: completedBefore)
                .filter { r in
                    guard r.completed, let done = r.completionDate else { return false }
                    if let completedAfter, done < completedAfter { return false }
                    if let completedBefore, done >= completedBefore { return false }
                    return true
                }
        } else {
            reminders = try await store.reminders(status: status, listIds: lists.map(\.id))
        }
        reminders = reminders.filter { policy.isVisible($0) }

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

        reminders.sort(by: sortOrder(for: byCompletion ? .completed : status))
        let truncated = reminders.count > limit
        let page = reminders.prefix(limit)
        if compact {
            return ListRemindersOutput(
                count: page.count, truncated: truncated, reminders: page.map { CompactReminderOutput($0, codec: codec) })
        }
        return ListRemindersOutput(
            count: page.count, truncated: truncated, reminders: page.map { ReminderOutput($0, codec: codec) })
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
        let draft = try draft(from: raw, lists: try await store.lists(), policy)
        let saved = try await store.create(draft)
        return ReminderEnvelope(reminder: ReminderOutput(saved, codec: codec))
    }

    struct BatchOutput: Encodable {
        let count: Int
        let reminders: [ReminderOutput]
    }

    func createReminders(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> BatchOutput {
        let args = try Arguments(raw, allowed: ["reminders"])
        guard let items = try args.array("reminders", maxCount: ToolCatalog.maxBatch) else {
            throw ToolError(.invalidArgument, "Missing required argument 'reminders'.")
        }
        let lists = try await store.lists()
        // Check every item before saving anything.
        var drafts: [ReminderDraft] = []
        for (index, item) in items.enumerated() {
            guard case .object(let object) = item else {
                throw ToolError(.invalidArgument, "reminders[\(index)] must be an object, got \(item.typeName).")
            }
            do {
                drafts.append(try draft(from: object, lists: lists, policy))
            } catch let error as ToolError {
                throw ToolError(error.code, "reminders[\(index)]: \(error.message) Nothing was created.")
            }
        }
        let saved = try await store.create(drafts)
        return BatchOutput(count: saved.count, reminders: saved.map { ReminderOutput($0, codec: codec) })
    }

    static let createKeys: Set<String> = [
        "list", "title", "notes", "due", "priority", "url", "alert_minutes_before", "recurrence",
    ]

    /// Validates the arguments of one new reminder (create_reminder or one create_reminders item).
    func draft(from raw: [String: JSONValue], lists: [ListRecord], _ policy: AccessPolicy) throws -> ReminderDraft {
        let args = try Arguments(raw, allowed: Self.createKeys)
        let list = try policy.resolveList(try args.requiredString("list"), in: lists)
        try requireModifiable(list, policy)
        let title = try validatedTitle(try args.requiredString("title"))
        let due = try args.string("due").map { try codec.parse($0) }

        var alarmDates: [Date] = []
        switch try args.nullableInteger("alert_minutes_before", range: 0...ToolCatalog.maxAlertMinutes) {
        case .absent:
            // Reminders only notifies through an alarm, so a due time gets one by default.
            if case .dateTime(let date)? = due { alarmDates = [date] }
        case .null:
            break
        case .value(let minutes):
            alarmDates = [try alarmDate(minutes: minutes, before: due)]
        }

        var recurrence: RecurrenceInfo?
        switch try args.nullableObject("recurrence") {
        case .absent, .null: break
        case .value(let object):
            guard due != nil else {
                throw ToolError(.invalidArgument, "'recurrence' needs a due date: pass 'due' as well.")
            }
            recurrence = try parseRecurrence(object)
        }

        return ReminderDraft(
            listId: list.id,
            title: title,
            notes: try args.string("notes"),
            due: due,
            priority: try args.integer("priority", range: 0...9),
            url: try args.string("url").map { try validatedURL($0) },
            alarmDates: alarmDates,
            recurrence: recurrence)
    }

    private func alarmDate(minutes: Int, before due: DueDate?) throws -> Date {
        guard case .dateTime(let date)? = due else {
            throw ToolError(
                .invalidArgument,
                "'alert_minutes_before' needs a due date with a time (YYYY-MM-DDTHH:MM). "
                    + "A date without a time has no notification time.")
        }
        return date.addingTimeInterval(-Double(minutes) * 60)
    }

    static let recurrenceKeys: Set<String> = [
        "frequency", "interval", "days_of_week", "days_of_month", "end_date", "occurrence_count",
    ]

    func parseRecurrence(_ raw: [String: JSONValue]) throws -> RecurrenceInfo {
        let args: Arguments
        do {
            args = try Arguments(raw, allowed: Self.recurrenceKeys)
        } catch let error as ToolError {
            throw ToolError(error.code, "recurrence: \(error.message)")
        }
        let text = try args.requiredString("frequency")
        guard let frequency = RecurrenceInfo.Frequency(rawValue: text.lowercased()) else {
            throw ToolError(
                .invalidArgument, "recurrence.frequency must be one of: daily, weekly, monthly, yearly.")
        }
        let interval = try args.integer("interval", range: 1...999) ?? 1

        var weekdays: [Int] = []
        if let items = try args.array("days_of_week", maxCount: 7) {
            guard frequency == .weekly else {
                throw ToolError(.invalidArgument, "recurrence.days_of_week only works with frequency 'weekly'.")
            }
            for item in items {
                guard case .string(let name) = item, let number = Weekday.number(for: name) else {
                    throw ToolError(
                        .invalidArgument,
                        "recurrence.days_of_week takes the names \(Weekday.names.joined(separator: ", ")).")
                }
                if !weekdays.contains(number) { weekdays.append(number) }
            }
            weekdays.sort()
        }

        var monthDays: [Int] = []
        if let items = try args.array("days_of_month", maxCount: 31) {
            guard frequency == .monthly else {
                throw ToolError(.invalidArgument, "recurrence.days_of_month only works with frequency 'monthly'.")
            }
            for item in items {
                guard case .number(let n) = item, n.rounded() == n, n != 0, (-31...31).contains(n) else {
                    throw ToolError(
                        .invalidArgument, "recurrence.days_of_month takes whole numbers 1…31, or -1 for the last day.")
                }
                if !monthDays.contains(Int(n)) { monthDays.append(Int(n)) }
            }
            monthDays.sort { ($0 < 0 ? 100 - $0 : $0) < ($1 < 0 ? 100 - $1 : $1) }
        }

        let count = try args.integer("occurrence_count", range: 1...999)
        var endDate: Date?
        if let text = try args.string("end_date") {
            guard count == nil else {
                throw ToolError(
                    .invalidArgument, "recurrence: pass either end_date or occurrence_count, not both.")
            }
            switch try codec.parse(text) {
            case .dateTime(let date):
                endDate = date
            case .date(let y, let m, let d):
                // The whole last day counts: end at 23:59:59 local time.
                endDate = codec.instant(of: .date(year: y, month: m, day: d))?.addingTimeInterval(86_399)
            }
        }
        return RecurrenceInfo(
            frequency: frequency, interval: interval, daysOfWeek: weekdays, daysOfMonth: monthDays,
            endDate: endDate, occurrenceCount: count)
    }

    func updateReminder(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> ReminderEnvelope {
        let args = try Arguments(
            raw,
            allowed: ["id", "title", "notes", "due", "priority", "url", "list", "alert_minutes_before", "recurrence"])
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

        let newDue: DueDate?
        switch patch.due {
        case .unchanged: newDue = existing.due
        case .clear: newDue = nil
        case .set(let due): newDue = due
        }

        switch try args.nullableInteger("alert_minutes_before", range: 0...ToolCatalog.maxAlertMinutes) {
        case .value(let minutes):
            patch.alarmDates = .set([try alarmDate(minutes: minutes, before: newDue)])
        case .null:
            patch.alarmDates = .clear
        case .absent:
            // A new due date moves the notification with it (keeping its lead time), so no
            // alarm keeps ringing at the old time.
            if patch.due != .unchanged {
                if case .dateTime(let date)? = newDue {
                    let lead = ReminderOutput.alertMinutes(due: existing.due, alarms: existing.alarms) ?? 0
                    patch.alarmDates = .set([date.addingTimeInterval(-Double(lead) * 60)])
                } else if existing.alarms.contains(where: \.isTimeBased) {
                    patch.alarmDates = .clear
                }
            }
        }

        switch try args.nullableObject("recurrence") {
        case .absent: break
        case .null: patch.recurrence = existing.recurrence.isEmpty ? .unchanged : .clear
        case .value(let object): patch.recurrence = .set(try parseRecurrence(object))
        }
        let repeats: Bool
        switch patch.recurrence {
        case .unchanged: repeats = !existing.recurrence.isEmpty
        case .clear: repeats = false
        case .set: repeats = true
        }
        if repeats && newDue == nil {
            throw ToolError(
                .invalidArgument,
                "A repeating reminder needs a due date. To remove the due date, also pass recurrence: null.")
        }

        let lists = try await store.lists()
        if let current = lists.first(where: { $0.id == existing.listId }) {
            try requireModifiable(current, policy)
        }
        if let reference = try args.string("list") {
            let target = try policy.resolveList(reference, in: lists)
            try requireModifiable(target, policy)
            if target.id != existing.listId { patch.listId = target.id }
        }

        guard !patch.isEmpty else {
            if raw.keys.contains("list") || raw.keys.contains("recurrence") {
                // Moving to the list it is already in: nothing to do.
                return ReminderEnvelope(reminder: ReminderOutput(existing, codec: codec))
            }
            throw ToolError(.invalidArgument, "Nothing to update: pass at least one field besides 'id'.")
        }
        let saved = try await store.update(id: existing.id, patch: patch)
        return ReminderEnvelope(reminder: ReminderOutput(saved, codec: codec))
    }

    func setCompleted(_ raw: [String: JSONValue], _ policy: AccessPolicy) async throws -> any Encodable {
        let args = try Arguments(raw, allowed: ["id", "ids", "completed"])
        let completed = try args.requiredBool("completed")
        let single = try args.string("id")
        let many = try args.array("ids", maxCount: ToolCatalog.maxBatch)
        guard (single == nil) != (many == nil) else {
            throw ToolError(.invalidArgument, "Pass either 'id' (one reminder) or 'ids' (several), not both or neither.")
        }
        if let many {
            var ids: [String] = []
            for item in many {
                guard case .string(let id) = item else {
                    throw ToolError(.invalidArgument, "'ids' must hold strings, got \(item.typeName).")
                }
                ids.append(id)
            }
            return try await setCompleted(ids: ids, completed: completed, policy)
        }
        let existing = try await findReminder(single!, policy)
        if let list = try await store.lists().first(where: { $0.id == existing.listId }) {
            try requireModifiable(list, policy)
        }
        let saved = try await store.setCompleted(id: existing.id, completed: completed)
        return ReminderEnvelope(reminder: ReminderOutput(saved, codec: codec))
    }

    private func setCompleted(ids: [String], completed: Bool, _ policy: AccessPolicy) async throws -> BatchOutput {
        // Resolve and check every reminder before changing anything.
        let lists = try await store.lists()
        var resolved: [String] = []
        for id in ids {
            let reminder = try await findReminder(id, policy)
            if let list = lists.first(where: { $0.id == reminder.listId }) {
                try requireModifiable(list, policy)
            }
            if !resolved.contains(reminder.id) { resolved.append(reminder.id) }
        }
        let saved = try await store.setCompleted(ids: resolved, completed: completed)
        return BatchOutput(count: saved.count, reminders: saved.map { ReminderOutput($0, codec: codec) })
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
            try requireModifiable(list, policy)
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

    private func requireModifiable(_ list: ListRecord, _ policy: AccessPolicy) throws {
        if !list.allowsModifications {
            throw ToolError(.listNotWritable, "The list '\(list.title)' does not allow changes.")
        }
        try policy.requireWritable(list)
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
