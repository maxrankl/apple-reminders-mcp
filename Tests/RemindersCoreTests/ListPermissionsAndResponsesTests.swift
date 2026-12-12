import Foundation
import Testing

@testable import RemindersCore

@Suite("Per-list read-only, lean responses and update check")
struct ListPermissionsAndResponsesTests {
    let utc = DateCodec(timeZone: TimeZone(identifier: "UTC")!)

    func call(
        _ store: InMemoryReminderStore, _ name: String, _ args: [String: JSONValue] = [:],
        config: ServerConfig = ServerConfig(allowDelete: true)
    ) async -> (ToolResult, [String: JSONValue]) {
        let result = await ToolService(store: store, codec: utc).call(name: name, arguments: args, config: config)
        return (result, (try? JSONValue.decodeObject(from: result.json)) ?? [:])
    }

    func code(_ obj: [String: JSONValue]) -> String? {
        if case .object(let e)? = obj["error"], case .string(let c)? = e["code"] { return c }
        return nil
    }

    func ids(_ obj: [String: JSONValue]) -> [String] {
        guard case .array(let items)? = obj["reminders"] else { return [] }
        return items.compactMap { if case .object(let o) = $0, case .string(let id)? = o["id"] { return id } else { return nil } }
    }

    // MARK: Per-list read-only

    let thesisReadOnly = ServerConfig(allowDelete: true, readOnlyListIDs: ["L-thesis"])

    func seeded() async -> InMemoryReminderStore {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "T", listId: "L-thesis", listTitle: "Masterarbeit", title: "Thesis task"))
        await store.seed(ReminderRecord(id: "P", listId: "L-private", listTitle: "Private", title: "Private task"))
        return store
    }

    @Test func readOnlyListBlocksEveryWrite() async {
        let store = await seeded()
        let attempts: [(String, [String: JSONValue])] = [
            ("create_reminder", ["list": .string("Masterarbeit"), "title": .string("x")]),
            ("create_reminders", ["reminders": .array([.object(["list": .string("Masterarbeit"), "title": .string("x")])])]),
            ("update_reminder", ["id": .string("T"), "title": .string("x")]),
            ("update_reminder", ["id": .string("P"), "list": .string("Masterarbeit")]),
            ("set_completed", ["id": .string("T"), "completed": .bool(true)]),
            ("set_completed", ["ids": .array([.string("P"), .string("T")]), "completed": .bool(true)]),
            ("delete_reminder", ["id": .string("T"), "confirm_title": .string("Thesis task")]),
        ]
        for (tool, args) in attempts {
            let (result, obj) = await call(store, tool, args, config: thesisReadOnly)
            #expect(result.isError && code(obj) == "read_only", "\(tool): \(result.text)")
        }
        #expect(await store.items.count == 2)
        #expect(await store.items["T"]?.title == "Thesis task")
        #expect(await store.items["P"]?.completed == false)
        #expect(await store.items["P"]?.listId == "L-private")
    }

    @Test func readOnlyListCanStillBeReadAndOtherListsChanged() async {
        let store = await seeded()
        let (read, readObj) = await call(store, "list_reminders", ["list": .string("Masterarbeit")], config: thesisReadOnly)
        #expect(!read.isError && ids(readObj) == ["T"])
        let (write, _) = await call(store, "set_completed", ["id": .string("P"), "completed": .bool(true)], config: thesisReadOnly)
        #expect(!write.isError)
    }

    @Test func listListsReportsWritable() async {
        let store = await seeded()
        let (_, obj) = await call(store, "list_lists", config: thesisReadOnly)
        guard case .array(let lists)? = obj["lists"] else { Issue.record("no lists"); return }
        var writable: [String: JSONValue] = [:]
        for case .object(let list) in lists {
            if case .string(let title)? = list["title"] { writable[title] = list["writable"] }
        }
        #expect(writable["Masterarbeit"] == .bool(false))
        #expect(writable["Private"] == .bool(true))
        #expect(writable["Shared"] == .bool(false), "a list that Reminders doesn't let you change")

        let (_, everything) = await call(store, "list_lists", config: ServerConfig(readOnly: true))
        if case .array(let all)? = everything["lists"] {
            for case .object(let list) in all { #expect(list["writable"] == .bool(false)) }
        }
    }

    @Test func appSettingsCarryReadOnlyListsIntoTheConfig() {
        let app = AppSettings(
            restrictLists: true, allowedListIDs: ["L-thesis"], readOnly: false, allowDelete: false,
            readOnlyListIDs: ["L-thesis"])
        let config = ServerConfig.effective(environment: EnvironmentConfig(), app: app)
        #expect(config.readOnlyListIDs == ["L-thesis"])
        #expect(ServerConfig.effective(environment: EnvironmentConfig(), app: nil).readOnlyListIDs.isEmpty)
    }

    @Test func settingsSavedByVersion01StillLoad() throws {
        let old = Data(#"{"restrictLists":true,"allowedListIDs":["A","B"],"readOnly":false,"allowDelete":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.allowedListIDs == ["A", "B"])
        #expect(settings.allowDelete)
        #expect(settings.readOnlyListIDs.isEmpty)
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(
            AppSettings(restrictLists: false, allowedListIDs: [], readOnly: true, allowDelete: false, readOnlyListIDs: ["X"])))
        #expect(roundTrip.readOnlyListIDs == ["X"] && roundTrip.readOnly)
    }

    // MARK: Lean responses

    @Test func countsSkipCompletedHistoryUnlessAsked() async {
        let store = await seeded()
        await store.seed(ReminderRecord(id: "D", listId: "L-private", listTitle: "Private", title: "Done", completed: true))
        let (_, lean) = await call(store, "list_lists")
        #expect(await store.fetches[.all] == nil, "no fetch of completed reminders")
        if case .array(let lists)? = lean["lists"], case .object(let first)? = lists.first {
            #expect(first["completed_count"] == .null)
        }
        let (_, full) = await call(store, "list_lists", ["include_completed_counts": .bool(true)])
        guard case .array(let lists)? = full["lists"] else { Issue.record("no lists"); return }
        for case .object(let list) in lists where list["title"] == .string("Private") {
            #expect(list["open_count"] == .number(1))
            #expect(list["completed_count"] == .number(1))
        }
    }

    @Test func compactShape() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(
            id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Write", notes: "long notes",
            due: .date(year: 2027, month: 1, day: 2), priority: 1, recurrence: [RecurrenceInfo(frequency: .daily)]))
        let (result, _) = await call(store, "list_reminders", ["compact": .bool(true)])
        #expect(
            result.text
                == #"{"count":1,"reminders":[{"completed":false,"due":"2027-01-02","id":"R1","list":"Masterarbeit","priority":1,"repeats":true,"title":"Write"}],"truncated":false}"#)
    }

    @Test func completedDateFilters() async {
        let store = InMemoryReminderStore()
        let day: TimeInterval = 86_400
        let base = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15T08:00Z
        await store.seed(ReminderRecord(id: "old", listId: "L-private", listTitle: "Private", title: "old", completed: true, completionDate: base.addingTimeInterval(-10 * day)))
        await store.seed(ReminderRecord(id: "mon", listId: "L-private", listTitle: "Private", title: "mon", completed: true, completionDate: base.addingTimeInterval(-1 * day)))
        await store.seed(ReminderRecord(id: "tue", listId: "L-private", listTitle: "Private", title: "tue", completed: true, completionDate: base))
        await store.seed(ReminderRecord(id: "open", listId: "L-private", listTitle: "Private", title: "open"))

        let (_, week) = await call(store, "list_reminders", ["completed_after": .string("2027-01-10")])
        #expect(ids(week) == ["tue", "mon"], "implies status completed, newest first")
        #expect(await store.completedRangeFetches == 1, "the date range goes to the store")

        let (_, window) = await call(store, "list_reminders", [
            "completed_after": .string("2027-01-01"), "completed_before": .string("2027-01-15T08:00:00Z"),
        ])
        #expect(ids(window) == ["mon", "old"], "before is exclusive, after inclusive")

        let (all, allObj) = await call(store, "list_reminders", ["status": .string("all"), "completed_after": .string("2027-01-15")])
        #expect(!all.isError && ids(allObj) == ["tue"])

        let (open, openObj) = await call(store, "list_reminders", ["status": .string("open"), "completed_after": .string("2027-01-10")])
        #expect(open.isError && code(openObj) == "invalid_argument")
    }

    // MARK: Update check

    @Test func versionComparison() {
        #expect(UpdateCheck.numbers("v0.2.0") == [0, 2, 0])
        #expect(UpdateCheck.numbers("1.10-beta.1") == [1, 10])
        #expect(UpdateCheck.numbers("latest") == nil)
        #expect(UpdateCheck.compare([0, 10, 0], [0, 9, 9]) == 1)
        #expect(UpdateCheck.compare([1, 0], [1, 0, 0]) == 0)
        #expect(UpdateCheck.compare([0, 1, 0], [0, 2]) == -1)
    }

    @Test func evaluatesGitHubsAnswer() throws {
        let newer = Data(#"{"tag_name":"v0.3.0","html_url":"https://github.com/maxrankl/apple-reminders-mcp/releases/tag/v0.3.0"}"#.utf8)
        let outcome = try UpdateCheck.evaluate(newer, currentVersion: "0.2.0")
        #expect(outcome.isNewer && outcome.latestVersion == "0.3.0")
        #expect(outcome.page.absoluteString == "https://github.com/maxrankl/apple-reminders-mcp/releases/tag/v0.3.0")

        let same = try UpdateCheck.evaluate(Data(#"{"tag_name":"v0.2.0"}"#.utf8), currentVersion: "0.2.0")
        #expect(!same.isNewer)
        #expect(same.page == UpdateCheck.releasesPage)

        let foreign = Data(#"{"tag_name":"v9.0.0","html_url":"https://evil.example/download"}"#.utf8)
        #expect(try UpdateCheck.evaluate(foreign, currentVersion: "0.2.0").page == UpdateCheck.releasesPage)

        #expect(throws: (any Error).self) { try UpdateCheck.evaluate(Data("{}".utf8), currentVersion: "0.2.0") }
    }
}
