import Foundation
import Testing

@testable import RemindersCore

@Suite("Alarms, recurrence and batch tools")
struct AlarmsRecurrenceBatchTests {
    let utc = DateCodec(timeZone: TimeZone(identifier: "UTC")!)

    func call(
        _ store: InMemoryReminderStore, _ name: String, _ args: [String: JSONValue] = [:],
        config: ServerConfig = ServerConfig(allowDelete: true)
    ) async -> (ToolResult, [String: JSONValue]) {
        let result = await ToolService(store: store, codec: utc).call(name: name, arguments: args, config: config)
        return (result, (try? JSONValue.decodeObject(from: result.json)) ?? [:])
    }

    func reminder(_ obj: [String: JSONValue]) -> [String: JSONValue] {
        if case .object(let r)? = obj["reminder"] { return r }
        return [:]
    }

    func code(_ obj: [String: JSONValue]) -> String? {
        if case .object(let e)? = obj["error"], case .string(let c)? = e["code"] { return c }
        return nil
    }

    func message(_ obj: [String: JSONValue]) -> String {
        if case .object(let e)? = obj["error"], case .string(let m)? = e["message"] { return m }
        return ""
    }

    func alarmDates(_ r: [String: JSONValue]) -> [String] {
        guard case .array(let alarms)? = r["alarms"] else { return [] }
        return alarms.compactMap { if case .object(let a) = $0, case .string(let d)? = a["date"] { return d } else { return nil } }
    }

    func create(_ store: InMemoryReminderStore, _ extra: [String: JSONValue]) async -> (ToolResult, [String: JSONValue]) {
        var args: [String: JSONValue] = ["list": .string("Masterarbeit"), "title": .string("t")]
        args.merge(extra) { $1 }
        return await call(store, "create_reminder", args)
    }

    // MARK: Alarms

    @Test func timedDueDateGetsAnAlarmByDefault() async {
        let store = InMemoryReminderStore()
        let (result, obj) = await create(store, ["due": .string("2027-01-15T09:00")])
        #expect(!result.isError, "\(result.text)")
        #expect(alarmDates(reminder(obj)) == ["2027-01-15T09:00:00+00:00"])
        #expect(reminder(obj)["alert_minutes_before"] == .number(0))
        #expect(reminder(obj)["has_alarms"] == .bool(true))
    }

    @Test func dateOnlyDueDateGetsNoAlarm() async {
        let store = InMemoryReminderStore()
        let (_, obj) = await create(store, ["due": .string("2027-01-15")])
        #expect(alarmDates(reminder(obj)).isEmpty)
        #expect(reminder(obj)["has_alarms"] == .bool(false))
    }

    @Test func alertLeadTimeAndOptOut() async {
        let store = InMemoryReminderStore()
        let (_, early) = await create(store, ["due": .string("2027-01-15T09:00"), "alert_minutes_before": .number(30)])
        #expect(alarmDates(reminder(early)) == ["2027-01-15T08:30:00+00:00"])
        #expect(reminder(early)["alert_minutes_before"] == .number(30))

        let (_, silent) = await create(store, ["due": .string("2027-01-15T09:00"), "alert_minutes_before": .null])
        #expect(alarmDates(reminder(silent)).isEmpty)
    }

    @Test func alertNeedsADueTime() async {
        let store = InMemoryReminderStore()
        let (dateOnly, obj) = await create(store, ["due": .string("2027-01-15"), "alert_minutes_before": .number(10)])
        #expect(dateOnly.isError && code(obj) == "invalid_argument")
        let (noDue, obj2) = await create(store, ["alert_minutes_before": .number(10)])
        #expect(noDue.isError && code(obj2) == "invalid_argument")
        let (tooLong, _) = await create(store, ["due": .string("2027-01-15T09:00"), "alert_minutes_before": .number(50_000)])
        #expect(tooLong.isError)
        #expect(await store.items.isEmpty)
    }

    @Test func changingTheDueTimeMovesTheAlarmAndKeepsTheLeadTime() async {
        let store = InMemoryReminderStore()
        let (_, created) = await create(store, ["due": .string("2027-01-15T09:00"), "alert_minutes_before": .number(15)])
        guard case .string(let id)? = reminder(created)["id"] else { Issue.record("no id"); return }

        let (_, moved) = await call(store, "update_reminder", ["id": .string(id), "due": .string("2027-01-16T10:00")])
        #expect(alarmDates(reminder(moved)) == ["2027-01-16T09:45:00+00:00"])

        let (_, retimed) = await call(store, "update_reminder", ["id": .string(id), "alert_minutes_before": .number(60)])
        #expect(alarmDates(reminder(retimed)) == ["2027-01-16T09:00:00+00:00"])

        let (_, dateOnly) = await call(store, "update_reminder", ["id": .string(id), "due": .string("2027-01-17")])
        #expect(alarmDates(reminder(dateOnly)).isEmpty, "no alarm keeps ringing at the old time")
    }

    @Test func addingATimeToAnOldReminderAddsAnAlarm() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Old"))
        let (_, obj) = await call(store, "update_reminder", ["id": .string("R1"), "due": .string("2027-02-01T08:00")])
        #expect(alarmDates(reminder(obj)) == ["2027-02-01T08:00:00+00:00"])
    }

    @Test func alertNullRemovesTimeAlarmsButKeepsLocationAlarms() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(
            id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Mixed",
            due: .dateTime(Date(timeIntervalSince1970: 1_800_000_000)),
            alarms: [
                AlarmInfo(.absolute(Date(timeIntervalSince1970: 1_800_000_000))),
                AlarmInfo(.location(title: "Office", proximity: "enter")),
            ]))
        let (_, obj) = await call(store, "update_reminder", ["id": .string("R1"), "alert_minutes_before": .null])
        guard case .array(let alarms)? = reminder(obj)["alarms"] else { Issue.record("no alarms"); return }
        #expect(alarms.count == 1)
        if case .object(let a) = alarms.first { #expect(a["type"] == .string("location")) }
    }

    // MARK: Recurrence

    @Test func createWeeklyOnWeekdays() async {
        let store = InMemoryReminderStore()
        let (result, obj) = await create(store, [
            "due": .string("2027-01-18T08:00"),
            "recurrence": .object([
                "frequency": .string("weekly"),
                "days_of_week": .array([.string("fri"), .string("mon"), .string("Mon")]),
                "occurrence_count": .number(10),
            ]),
        ])
        #expect(!result.isError, "\(result.text)")
        let r = reminder(obj)
        #expect(r["recurrence"] == .string("every week on Mon, Fri, 10 times"))
        guard case .object(let rule)? = r["recurrence_rule"] else { Issue.record("no rule"); return }
        #expect(rule["days_of_week"] == .array([.string("mon"), .string("fri")]))
        #expect(rule["interval"] == .number(1))
        #expect(rule["occurrence_count"] == .number(10))
    }

    @Test func monthlyWithEndDateCoversTheWholeLastDay() async {
        let store = InMemoryReminderStore()
        let (_, obj) = await create(store, [
            "due": .string("2027-01-01"),
            "recurrence": .object([
                "frequency": .string("monthly"), "interval": .number(2),
                "days_of_month": .array([.number(-1), .number(15), .number(1)]),
                "end_date": .string("2027-12-31"),
            ]),
        ])
        guard case .object(let rule)? = reminder(obj)["recurrence_rule"] else { Issue.record("no rule"); return }
        #expect(rule["days_of_month"] == .array([.number(1), .number(15), .number(-1)]))
        #expect(rule["end_date"] == .string("2027-12-31T23:59:59+00:00"))
        #expect(reminder(obj)["recurrence"] == .string("every 2 months on day 1, 15, -1 until 2027-12-31T23:59:59+00:00"))
    }

    @Test(arguments: [
        ["frequency": JSONValue.string("hourly")],
        ["frequency": .string("daily"), "days_of_week": .array([.string("mon")])],
        ["frequency": .string("weekly"), "days_of_month": .array([.number(1)])],
        ["frequency": .string("weekly"), "days_of_week": .array([.string("monday")])],
        ["frequency": .string("monthly"), "days_of_month": .array([.number(0)])],
        ["frequency": .string("daily"), "end_date": .string("2027-02-01"), "occurrence_count": .number(3)],
        ["frequency": .string("daily"), "interval": .number(0)],
        ["frequency": .string("daily"), "every": .number(2)],
        ["interval": .number(2)],
    ])
    func invalidRecurrenceIsRejected(_ rule: [String: JSONValue]) async {
        let store = InMemoryReminderStore()
        let (result, obj) = await create(store, ["due": .string("2027-01-01"), "recurrence": .object(rule)])
        #expect(result.isError && code(obj) == "invalid_argument", "\(result.text)")
        #expect(await store.items.isEmpty)
    }

    @Test func recurrenceNeedsADueDate() async {
        let store = InMemoryReminderStore()
        let (result, obj) = await create(store, ["recurrence": .object(["frequency": .string("daily")])])
        #expect(result.isError && code(obj) == "invalid_argument")

        await store.seed(ReminderRecord(
            id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Daily",
            due: .date(year: 2027, month: 1, day: 1), recurrence: [RecurrenceInfo(frequency: .daily)]))
        let (clearDue, clearObj) = await call(store, "update_reminder", ["id": .string("R1"), "due": .null])
        #expect(clearDue.isError && code(clearObj) == "invalid_argument")
        #expect(await store.items["R1"]?.due != nil)

        let (both, bothObj) = await call(store, "update_reminder", ["id": .string("R1"), "due": .null, "recurrence": .null])
        #expect(!both.isError, "\(both.text)")
        #expect(reminder(bothObj)["recurrence"] == .null)
        #expect(reminder(bothObj)["due"] == .null)
    }

    @Test func updateSetsAndClearsRecurrence() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(
            id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Water plants",
            due: .date(year: 2027, month: 1, day: 3)))
        let (_, set) = await call(store, "update_reminder", [
            "id": .string("R1"), "recurrence": .object(["frequency": .string("yearly")]),
        ])
        #expect(reminder(set)["recurrence"] == .string("every year"))
        let (_, cleared) = await call(store, "update_reminder", ["id": .string("R1"), "recurrence": .null])
        #expect(reminder(cleared)["recurrence"] == .null)
        let (again, _) = await call(store, "update_reminder", ["id": .string("R1"), "recurrence": .null])
        #expect(!again.isError, "clearing a rule that isn't there is not an error")
    }

    // MARK: create_reminders

    @Test func createRemindersCreatesAll() async {
        let store = InMemoryReminderStore()
        let (result, obj) = await call(store, "create_reminders", [
            "reminders": .array([
                .object(["list": .string("Private"), "title": .string("Milk")]),
                .object(["list": .string("Private"), "title": .string("Eggs"), "due": .string("2027-01-02T18:00")]),
            ]),
        ])
        #expect(!result.isError, "\(result.text)")
        #expect(obj["count"] == .number(2))
        guard case .array(let items)? = obj["reminders"], items.count == 2,
            case .object(let eggs) = items[1]
        else { Issue.record("bad shape: \(result.text)"); return }
        #expect(eggs["title"] == .string("Eggs"))
        #expect(alarmDates(eggs) == ["2027-01-02T18:00:00+00:00"])
        #expect(await store.batchCount == 1)
    }

    @Test func createRemindersCreatesNothingWhenOneItemIsInvalid() async {
        let store = InMemoryReminderStore()
        let (result, obj) = await call(store, "create_reminders", [
            "reminders": .array([
                .object(["list": .string("Private"), "title": .string("Fine")]),
                .object(["list": .string("Shared"), "title": .string("Read-only list")]),
            ]),
        ])
        #expect(result.isError && code(obj) == "list_not_writable")
        #expect(message(obj).hasPrefix("reminders[1]:"))
        #expect(await store.items.isEmpty)
    }

    @Test func createRemindersRollsBackWhenSavingFails() async {
        let store = InMemoryReminderStore()
        await store.setFailBatchOnTitle("Boom")
        let (result, _) = await call(store, "create_reminders", [
            "reminders": .array([
                .object(["list": .string("Private"), "title": .string("First")]),
                .object(["list": .string("Private"), "title": .string("Boom")]),
            ]),
        ])
        #expect(result.isError)
        #expect(await store.items.isEmpty)
    }

    @Test func createRemindersLimits() async {
        let store = InMemoryReminderStore()
        let item = JSONValue.object(["list": .string("Private"), "title": .string("x")])
        let (tooMany, _) = await call(store, "create_reminders", ["reminders": .array(Array(repeating: item, count: 51))])
        #expect(tooMany.isError)
        let (empty, _) = await call(store, "create_reminders", ["reminders": .array([])])
        #expect(empty.isError)
        let (notObject, _) = await call(store, "create_reminders", ["reminders": .array([.string("Milk")])])
        #expect(notObject.isError)
        #expect(await store.items.isEmpty)
    }

    @Test func createRemindersRespectsTheAllowlist() async {
        let store = InMemoryReminderStore()
        let (result, obj) = await call(
            store, "create_reminders",
            ["reminders": .array([.object(["list": .string("Private"), "title": .string("x")])])],
            config: ServerConfig(allowedListTitles: ["Masterarbeit"]))
        #expect(result.isError && code(obj) == "list_not_allowed")
    }

    // MARK: set_completed with ids

    @Test func setCompletedWithIds() async {
        let store = InMemoryReminderStore()
        for id in ["A", "B", "C"] {
            await store.seed(ReminderRecord(id: id, externalId: "X-\(id)", listId: "L-private", listTitle: "Private", title: id))
        }
        let (result, obj) = await call(store, "set_completed", [
            "ids": .array([.string("A"), .string("X-B"), .string("A")]), "completed": .bool(true),
        ])
        #expect(!result.isError, "\(result.text)")
        #expect(obj["count"] == .number(2), "duplicates are changed once")
        #expect(await store.items["A"]?.completed == true)
        #expect(await store.items["B"]?.completed == true)
        #expect(await store.items["C"]?.completed == false)
    }

    @Test func setCompletedWithIdsChangesNothingWhenOneIsMissing() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "A", listId: "L-private", listTitle: "Private", title: "A"))
        await store.seed(ReminderRecord(id: "S", listId: "L-thesis", listTitle: "Masterarbeit", title: "S"))
        let (missing, missingObj) = await call(store, "set_completed", [
            "ids": .array([.string("A"), .string("nope")]), "completed": .bool(true),
        ])
        #expect(missing.isError && code(missingObj) == "not_found")
        #expect(await store.items["A"]?.completed == false)

        let (hidden, hiddenObj) = await call(
            store, "set_completed", ["ids": .array([.string("A"), .string("S")]), "completed": .bool(true)],
            config: ServerConfig(allowedListTitles: ["Private"]))
        #expect(hidden.isError && code(hiddenObj) == "not_found", "reminders outside the allowlist stay invisible")
        #expect(await store.items["A"]?.completed == false)
    }

    @Test func setCompletedNeedsExactlyOneOfIdAndIds() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "A", listId: "L-private", listTitle: "Private", title: "A"))
        let (both, _) = await call(store, "set_completed", [
            "id": .string("A"), "ids": .array([.string("A")]), "completed": .bool(true),
        ])
        #expect(both.isError)
        let (neither, _) = await call(store, "set_completed", ["completed": .bool(true)])
        #expect(neither.isError)
        let (single, obj) = await call(store, "set_completed", ["id": .string("A"), "completed": .bool(true)])
        #expect(!single.isError && reminder(obj)["completed"] == .bool(true), "the single form is unchanged")
    }
}
