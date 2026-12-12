#if canImport(EventKit)
import CoreLocation
import EventKit
import Foundation
import RemindersCore

/// The only place in the project that talks to EventKit.
///
/// - Public EventKit API only. Nothing reads the Reminders database files directly.
/// - All access to the `EKEventStore` is serialised by this actor; fetch callbacks are
///   bridged with continuations, so nothing blocks the main thread.
/// - External edits (iPhone, iCloud) become visible because every tool call runs
///   `refreshSourcesIfNecessary()` and, after an `EKEventStoreChanged` notification,
///   `reset()` before reading.
public actor EventKitReminderStore: ReminderStore {
    private let store = EKEventStore()
    private let codec: DateCodec
    private var storeChanged = false
    private var observer: NSObjectProtocol?

    public init(codec: DateCodec = DateCodec()) {
        self.codec = codec
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: Authorization

    /// Maps the raw status so the code compiles against every SDK: on macOS 14+ raw value 3
    /// is `.fullAccess` (formerly `.authorized`) and 4 is `.writeOnly`.
    public static func currentAuthorization() -> AuthorizationState {
        switch EKEventStore.authorizationStatus(for: .reminder).rawValue {
        case 0: return .notDetermined
        case 1: return .restricted
        case 2: return .denied
        case 3: return .fullAccess
        case 4: return .writeOnly
        default: return .unknown
        }
    }

    public func authorizationStatus() async -> AuthorizationState {
        Self.currentAuthorization()
    }

    /// Shows the system permission prompt if no decision has been made yet.
    /// macOS 14+: `requestFullAccessToReminders`; older: `requestAccess(to: .reminder)`.
    public func requestAccess() async -> AuthorizationState {
        do {
            if #available(macOS 14.0, *) {
                _ = try await store.requestFullAccessToReminders()
            } else {
                _ = try await store.requestAccess(to: .reminder)
            }
        } catch {
            Log.error("Requesting Reminders access failed: \(error.localizedDescription)")
        }
        let status = Self.currentAuthorization()
        if status == .fullAccess {
            // Make sure the store sees the data that just became accessible.
            store.reset()
        }
        return status
    }

    // MARK: Freshness

    public func prepareForCall() async {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged, object: store, queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                Task { await self.markChanged() }
            }
        }
        store.refreshSourcesIfNecessary()
        if storeChanged {
            storeChanged = false
            store.reset()
        }
    }

    private func markChanged() {
        storeChanged = true
    }

    // MARK: Reading

    public func lists() async throws -> [ListRecord] {
        store.calendars(for: .reminder).map(Self.listRecord)
    }

    public func reminders(status: ReminderStatusFilter, listIds: [String]) async throws -> [ReminderRecord] {
        let calendars = listIds.compactMap { store.calendar(withIdentifier: $0) }
            .filter { $0.allowedEntityTypes.contains(.reminder) }
        // Never pass an empty array: EventKit treats `nil` as "all calendars", and we must not
        // widen the query by accident.
        guard !calendars.isEmpty else { return [] }

        let predicate: NSPredicate
        switch status {
        case .open:
            predicate = store.predicateForIncompleteReminders(
                withDueDateStarting: nil, ending: nil, calendars: calendars)
        case .completed:
            predicate = store.predicateForCompletedReminders(
                withCompletionDateStarting: nil, ending: nil, calendars: calendars)
        case .all:
            predicate = store.predicateForReminders(in: calendars)
        }
        return await fetch(predicate)
    }

    public func completedReminders(listIds: [String], from: Date?, to: Date?) async throws -> [ReminderRecord] {
        let calendars = listIds.compactMap { store.calendar(withIdentifier: $0) }
            .filter { $0.allowedEntityTypes.contains(.reminder) }
        guard !calendars.isEmpty else { return [] }  // never widen to all calendars
        return await fetch(
            store.predicateForCompletedReminders(withCompletionDateStarting: from, ending: to, calendars: calendars))
    }

    public func reminder(id: String) async throws -> ReminderRecord? {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return nil }
        return Self.record(from: reminder, codec: codec)
    }

    public func reminders(externalId: String) async throws -> [ReminderRecord] {
        store.calendarItems(withExternalIdentifier: externalId)
            .compactMap { $0 as? EKReminder }
            .map { Self.record(from: $0, codec: codec) }
    }

    /// Bridges `fetchReminders(matching:completion:)` (callback on a background queue) to
    /// async/await. The EKReminder objects are converted to value types inside the callback.
    private func fetch(_ predicate: NSPredicate) async -> [ReminderRecord] {
        let codec = self.codec
        return await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { reminders in
                let records = (reminders ?? []).map { Self.record(from: $0, codec: codec) }
                continuation.resume(returning: records)
            }
        }
    }

    // MARK: Writing (save(_:commit: true), then re-read from the store)

    public func create(_ draft: ReminderDraft) async throws -> ReminderRecord {
        let reminder = try makeReminder(draft)
        try save(reminder)
        return try reread(reminder.calendarItemIdentifier)
    }

    public func create(_ drafts: [ReminderDraft]) async throws -> [ReminderRecord] {
        var created: [EKReminder] = []
        do {
            for draft in drafts {
                let reminder = try makeReminder(draft)
                try store.save(reminder, commit: false)
                created.append(reminder)
            }
            try store.commit()
        } catch {
            store.reset()  // drop everything that was not committed: all or nothing
            if let error = error as? ToolError { throw error }
            throw ToolError(.storeError, "Could not save the reminders; none was created: \(error.localizedDescription)")
        }
        return try created.map { try reread($0.calendarItemIdentifier) }
    }

    private func makeReminder(_ draft: ReminderDraft) throws -> EKReminder {
        guard let calendar = store.calendar(withIdentifier: draft.listId) else {
            throw ToolError(.notFound, "The list no longer exists.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = draft.title
        reminder.notes = draft.notes
        reminder.priority = draft.priority ?? 0
        if let url = draft.url { reminder.url = URL(string: url) }
        if let due = draft.due { reminder.dueDateComponents = components(for: due) }
        for date in draft.alarmDates { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
        if let rule = draft.recurrence { reminder.recurrenceRules = [Self.rule(from: rule)] }
        return reminder
    }

    public func update(id: String, patch: ReminderPatch) async throws -> ReminderRecord {
        let reminder = try existing(id)
        if let title = patch.title { reminder.title = title }
        switch patch.notes {
        case .unchanged: break
        case .clear: reminder.notes = nil
        case .set(let notes): reminder.notes = notes
        }
        switch patch.due {
        case .unchanged: break
        case .clear: reminder.dueDateComponents = nil
        case .set(let due): reminder.dueDateComponents = components(for: due)
        }
        switch patch.url {
        case .unchanged: break
        case .clear: reminder.url = nil
        case .set(let url): reminder.url = URL(string: url)
        }
        if let priority = patch.priority { reminder.priority = priority }
        switch patch.alarmDates {
        case .unchanged: break
        case .clear: replaceTimeAlarms(of: reminder, with: [])
        case .set(let dates): replaceTimeAlarms(of: reminder, with: dates)
        }
        switch patch.recurrence {
        case .unchanged: break
        case .clear: reminder.recurrenceRules = nil
        case .set(let rule): reminder.recurrenceRules = [Self.rule(from: rule)]
        }
        if let listId = patch.listId {
            guard let target = store.calendar(withIdentifier: listId) else {
                throw ToolError(.notFound, "The target list no longer exists.")
            }
            reminder.calendar = target
        }
        try save(reminder)
        return try reread(reminder.calendarItemIdentifier)
    }

    public func setCompleted(id: String, completed: Bool) async throws -> ReminderRecord {
        let reminder = try existing(id)
        reminder.isCompleted = completed  // also sets/clears completionDate
        try save(reminder)
        return try reread(reminder.calendarItemIdentifier)
    }

    public func setCompleted(ids: [String], completed: Bool) async throws -> [ReminderRecord] {
        do {
            for id in ids {
                let reminder = try existing(id)
                reminder.isCompleted = completed
                try store.save(reminder, commit: false)
            }
            try store.commit()
        } catch {
            store.reset()
            if let error = error as? ToolError { throw error }
            throw ToolError(.storeError, "Could not save the reminders; none was changed: \(error.localizedDescription)")
        }
        return try ids.map { try reread($0) }
    }

    /// Replaces time and relative alarms; location alarms stay.
    private func replaceTimeAlarms(of reminder: EKReminder, with dates: [Date]) {
        for alarm in reminder.alarms ?? [] where alarm.structuredLocation == nil {
            reminder.removeAlarm(alarm)
        }
        for date in dates { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
    }

    public func delete(id: String) async throws {
        let reminder = try existing(id)
        do {
            try store.remove(reminder, commit: true)
        } catch {
            throw ToolError(.storeError, "Could not delete the reminder: \(error.localizedDescription)")
        }
    }

    private func existing(_ id: String) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw ToolError(.notFound, "No reminder with id '\(id)'.")
        }
        return reminder
    }

    private func save(_ reminder: EKReminder) throws {
        do {
            try store.save(reminder, commit: true)
        } catch {
            throw ToolError(.storeError, "Could not save the reminder: \(error.localizedDescription)")
        }
    }

    private func reread(_ id: String) throws -> ReminderRecord {
        guard let saved = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw ToolError(.storeError, "The reminder was saved but could not be read back.")
        }
        return Self.record(from: saved, codec: codec)
    }

    // MARK: Conversion

    private func components(for due: DueDate) -> DateComponents {
        switch due {
        case .date(let year, let month, let day):
            // No hour/minute: Reminders shows this as a day without time.
            return DateComponents(year: year, month: month, day: day)
        case .dateTime(let date):
            return codec.components(of: date)
        }
    }

    static func listRecord(_ calendar: EKCalendar) -> ListRecord {
        ListRecord(
            id: calendar.calendarIdentifier,
            title: calendar.title,
            sourceTitle: calendar.source?.title ?? "",
            sourceType: sourceType(calendar.source),
            allowsModifications: calendar.allowsContentModifications)
    }

    static func sourceType(_ source: EKSource?) -> String {
        guard let source else { return "unknown" }
        switch source.sourceType {
        case .local: return "local"
        case .exchange: return "exchange"
        case .calDAV: return "caldav"
        case .mobileMe: return "mobileme"
        case .subscribed: return "subscribed"
        case .birthdays: return "birthdays"
        @unknown default: return "unknown"
        }
    }

    static func record(from reminder: EKReminder, codec: DateCodec) -> ReminderRecord {
        let notes = reminder.notes.flatMap { $0.isEmpty ? nil : $0 }
        return ReminderRecord(
            id: reminder.calendarItemIdentifier,
            externalId: reminder.calendarItemExternalIdentifier,
            listId: reminder.calendar?.calendarIdentifier ?? "",
            listTitle: reminder.calendar?.title ?? "",
            title: reminder.title ?? "",
            notes: notes,
            due: dueDate(from: reminder.dueDateComponents, codec: codec),
            priority: reminder.priority,
            completed: reminder.isCompleted,
            completionDate: reminder.completionDate,
            url: reminder.url?.absoluteString,
            creationDate: reminder.creationDate,
            modificationDate: reminder.lastModifiedDate,
            hasAlarms: reminder.hasAlarms,
            alarms: (reminder.alarms ?? []).map(alarm),
            recurrence: (reminder.recurrenceRules ?? []).map(recurrence))
    }

    static func alarm(_ alarm: EKAlarm) -> AlarmInfo {
        if let place = alarm.structuredLocation {
            let proximity: String
            switch alarm.proximity {
            case .enter: proximity = "enter"
            case .leave: proximity = "leave"
            default: proximity = "none"
            }
            return AlarmInfo(.location(title: place.title, proximity: proximity))
        }
        if let date = alarm.absoluteDate { return AlarmInfo(.absolute(date)) }
        return AlarmInfo(.relative(alarm.relativeOffset))
    }

    static func rule(from info: RecurrenceInfo) -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency
        switch info.frequency {
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        }
        let days = info.daysOfWeek.compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } }
        let end: EKRecurrenceEnd?
        if let date = info.endDate {
            end = EKRecurrenceEnd(end: date)
        } else if let count = info.occurrenceCount {
            end = EKRecurrenceEnd(occurrenceCount: count)
        } else {
            end = nil
        }
        return EKRecurrenceRule(
            recurrenceWith: frequency, interval: info.interval,
            daysOfTheWeek: days.isEmpty ? nil : days,
            daysOfTheMonth: info.daysOfMonth.isEmpty ? nil : info.daysOfMonth.map { NSNumber(value: $0) },
            monthsOfTheYear: info.monthsOfYear.isEmpty ? nil : info.monthsOfYear.map { NSNumber(value: $0) },
            weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end)
    }

    static func dueDate(from components: DateComponents?, codec: DateCodec) -> DueDate? {
        guard let c = components, let year = c.year, let month = c.month, let day = c.day else {
            return nil
        }
        guard let hour = c.hour, hour != NSDateComponentUndefined else {
            return .date(year: year, month: month, day: day)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = c.timeZone ?? codec.timeZone
        let minute = (c.minute == nil || c.minute == NSDateComponentUndefined) ? 0 : c.minute!
        let second = (c.second == nil || c.second == NSDateComponentUndefined) ? 0 : c.second!
        let plain = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let date = calendar.date(from: plain) else {
            return .date(year: year, month: month, day: day)
        }
        return .dateTime(date)
    }

    static func recurrence(_ rule: EKRecurrenceRule) -> RecurrenceInfo {
        let frequency: RecurrenceInfo.Frequency
        switch rule.frequency {
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        @unknown default: frequency = .daily
        }
        let end = rule.recurrenceEnd
        return RecurrenceInfo(
            frequency: frequency,
            interval: rule.interval,
            daysOfWeek: (rule.daysOfTheWeek ?? []).map { $0.dayOfTheWeek.rawValue },
            daysOfMonth: (rule.daysOfTheMonth ?? []).map { $0.intValue },
            monthsOfYear: (rule.monthsOfTheYear ?? []).map { $0.intValue },
            endDate: end?.endDate,
            occurrenceCount: (end?.occurrenceCount ?? 0) > 0 ? end?.occurrenceCount : nil)
    }

    // MARK: Throwaway test list (self-test and feature probe only)

    /// Creates the list `MCP-Test` if needed. The name is fixed; no other list can be
    /// created or removed through this code path.
    public func ensureTestList() throws -> (list: ListRecord, created: Bool) {
        if let existing = store.calendars(for: .reminder).first(where: { $0.title == SelfTest.listName }) {
            return (Self.listRecord(existing), false)
        }
        let calendar = EKCalendar(for: .reminder, eventStore: store)
        calendar.title = SelfTest.listName
        guard
            let source = store.defaultCalendarForNewReminders()?.source
                ?? store.sources.first(where: { !$0.calendars(for: .reminder).isEmpty })
        else {
            throw ToolError(.storeError, "No account that can hold reminder lists was found.")
        }
        calendar.source = source
        do {
            try store.saveCalendar(calendar, commit: true)
        } catch {
            throw ToolError(.storeError, "Could not create the list \(SelfTest.listName): \(error.localizedDescription)")
        }
        return (Self.listRecord(calendar), true)
    }

    /// Removes the temporary `MCP-Test` list created by `ensureTestList`, by its identifier, so
    /// a list of the same name that the user made themselves is never touched.
    @discardableResult
    public func removeTestList(id: String) throws -> Bool {
        guard let list = store.calendar(withIdentifier: id), list.title == SelfTest.listName else { return false }
        try store.removeCalendar(list, commit: true)
        return true
    }

    // MARK: Feature probe

    /// Checks which reminder features EventKit exposes, by saving a probe reminder with
    /// a time alarm, a relative alarm and a location alarm into `MCP-Test` and reading it back.
    public func featureProbe() async -> [String] {
        var lines: [String] = []
        guard Self.currentAuthorization() == .fullAccess else {
            return ["Reminders access is not granted; grant it first."]
        }
        var createdList = false
        var createdListID: String?
        do {
            let (list, created) = try ensureTestList()
            createdList = created
            createdListID = list.id
            guard let calendar = store.calendar(withIdentifier: list.id) else {
                return ["The MCP-Test list could not be opened."]
            }

            let reminder = EKReminder(eventStore: store)
            reminder.calendar = calendar
            reminder.title = "MCP feature probe"
            let tomorrow = Date().addingTimeInterval(86_400)
            reminder.dueDateComponents = codec.components(of: tomorrow)
            reminder.startDateComponents = codec.components(of: tomorrow.addingTimeInterval(-3600))
            reminder.location = "MCP probe place"

            reminder.addAlarm(EKAlarm(absoluteDate: tomorrow.addingTimeInterval(-1800)))
            reminder.addAlarm(EKAlarm(relativeOffset: -900))
            let place = EKStructuredLocation(title: "MCP probe location")
            place.geoLocation = CLLocation(latitude: 48.137, longitude: 11.575)
            place.radius = 150
            let locationAlarm = EKAlarm()
            locationAlarm.structuredLocation = place
            locationAlarm.proximity = .enter
            reminder.addAlarm(locationAlarm)

            try store.save(reminder, commit: true)
            let id = reminder.calendarItemIdentifier
            store.reset()

            guard let saved = store.calendarItem(withIdentifier: id) as? EKReminder else {
                return ["The probe reminder could not be read back."]
            }
            let alarms = saved.alarms ?? []
            lines.append("Saved a probe reminder with 3 alarms; read back \(alarms.count).")
            for alarm in alarms {
                if let place = alarm.structuredLocation {
                    let proximity = alarm.proximity == .enter ? "enter" : alarm.proximity == .leave ? "leave" : "none"
                    lines.append(
                        "  location alarm: SUPPORTED (EKAlarm.structuredLocation '\(place.title ?? "")', "
                            + "proximity \(proximity), radius \(Int(place.radius)) m)")
                } else if let absolute = alarm.absoluteDate {
                    lines.append("  time alarm: SUPPORTED (EKAlarm.absoluteDate \(codec.format(absolute)))")
                } else {
                    lines.append(
                        "  relative alarm: SUPPORTED (EKAlarm.relativeOffset \(Int(alarm.relativeOffset)) s, "
                            + "relative to the due date)")
                }
            }
            lines.append(
                "  start date: " + (saved.startDateComponents != nil ? "SUPPORTED (startDateComponents)" : "not kept"))
            lines.append("  location text: " + (saved.location == "MCP probe place" ? "SUPPORTED (location)" : "not kept"))
            lines.append("No public EventKit API (nothing to test): list sections/groups, tags, subtasks, flagged.")
            lines.append(
                "'Early reminder' has no dedicated API; the closest public equivalent is a relative alarm.")

            try store.remove(saved, commit: true)
            lines.append("Probe reminder removed.")
        } catch {
            lines.append("Probe failed: \(error.localizedDescription)")
        }
        if createdList, let createdListID {
            _ = try? removeTestList(id: createdListID)
            lines.append("Temporary list MCP-Test removed.")
        }
        return lines
    }
}
#endif
