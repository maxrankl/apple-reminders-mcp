import Foundation
import Testing

@testable import RemindersCore

@Suite("JSON shapes, schemas and tool behaviour")
struct JSONShapeTests {
    let utc = DateCodec(timeZone: TimeZone(identifier: "UTC")!)

    func service(_ store: InMemoryReminderStore) -> ToolService {
        ToolService(store: store, codec: utc)
    }

    func call(_ store: InMemoryReminderStore, _ name: String, _ args: [String: JSONValue] = [:], config: ServerConfig = ServerConfig(allowDelete: true)) async -> (ToolResult, [String: JSONValue]) {
        let result = await service(store).call(name: name, arguments: args, config: config)
        return (result, (try? JSONValue.decodeObject(from: result.json)) ?? [:])
    }

    static let reminderKeys: Set<String> = [
        "id", "external_id", "list", "title", "notes", "due", "due_type", "priority", "priority_label",
        "completed", "completion_date", "url", "creation_date", "modification_date", "has_alarms", "recurrence",
        "alarms", "alert_minutes_before", "recurrence_rule",
    ]

    @Test func reminderHasEveryKeyEvenWhenEmpty() async throws {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Bare"))
        let (result, obj) = await call(store, "get_reminder", ["id": .string("R1")])
        #expect(!result.isError)
        guard case .object(let r)? = obj["reminder"] else {
            Issue.record("missing reminder object: \(result.text)")
            return
        }
        #expect(Set(r.keys) == Self.reminderKeys)
        #expect(r["notes"] == .null)
        #expect(r["due"] == .null)
        #expect(r["due_type"] == .null)
        #expect(r["recurrence"] == .null)
        #expect(r["recurrence_rule"] == .null)
        #expect(r["alarms"] == .array([]))
        #expect(r["alert_minutes_before"] == .null)
        #expect(r["priority_label"] == .string("none"))
        #expect(r["list"] == .object(["id": .string("L-thesis"), "title": .string("Masterarbeit")]))
    }

    @Test func fullReminderShape() throws {
        let record = ReminderRecord(
            id: "R9", externalId: "EXT9", listId: "L-thesis", listTitle: "Masterarbeit", title: "Submit",
            notes: "PDF", due: .dateTime(Date(timeIntervalSince1970: 1_800_000_000)), priority: 1, completed: true,
            completionDate: Date(timeIntervalSince1970: 1_800_000_060), url: "https://uni.example/upload",
            creationDate: Date(timeIntervalSince1970: 1_700_000_000), modificationDate: Date(timeIntervalSince1970: 1_700_000_100),
            alarms: [AlarmInfo(.absolute(Date(timeIntervalSince1970: 1_800_000_000 - 900)))],
            recurrence: [RecurrenceInfo(frequency: .weekly, interval: 2, daysOfWeek: [2, 4])])
        let data = try ToolService.encoder.encode(ReminderOutput(record, codec: utc))
        let json = String(decoding: data, as: UTF8.self)
        #expect(
            json
                == #"{"alarms":[{"date":"2027-01-15T07:45:00+00:00","offset_minutes":null,"proximity":null,"title":null,"type":"time"}],"alert_minutes_before":15,"completed":true,"completion_date":"2027-01-15T08:01:00+00:00","creation_date":"2023-11-14T22:13:20+00:00","due":"2027-01-15T08:00:00+00:00","due_type":"date_time","external_id":"EXT9","has_alarms":true,"id":"R9","list":{"id":"L-thesis","title":"Masterarbeit"},"modification_date":"2023-11-14T22:15:00+00:00","notes":"PDF","priority":1,"priority_label":"high","recurrence":"every 2 weeks on Mon, Wed","recurrence_rule":{"days_of_month":[],"days_of_week":["mon","wed"],"end_date":null,"frequency":"weekly","interval":2,"months_of_year":[],"occurrence_count":null},"title":"Submit","url":"https://uni.example/upload"}"#
        )
    }

    @Test func listListsShapeAndCounts() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "a"))
        await store.seed(ReminderRecord(id: "R2", listId: "L-thesis", listTitle: "Masterarbeit", title: "b", completed: true))
        await store.seed(ReminderRecord(id: "R3", listId: "L-thesis", listTitle: "Masterarbeit", title: "c"))
        let berlin = DateCodec(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let service = ToolService(store: store, codec: berlin, clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        let result = await service.call(
            name: "list_lists", arguments: [:], config: ServerConfig(allowedListTitles: ["Masterarbeit"]))
        let obj = (try? JSONValue.decodeObject(from: result.json)) ?? [:]
        #expect(
            result.text
                == #"{"allowlist_active":true,"lists":[{"allows_modifications":true,"completed_count":null,"id":"L-thesis","open_count":2,"source":{"title":"iCloud","type":"caldav"},"title":"Masterarbeit","writable":true}],"now":"2027-01-15T09:00:00+01:00","time_zone":"Europe/Berlin"}"#
        )
        #expect(obj["allowlist_active"] == .bool(true))
    }

    @Test func errorShape() async {
        let store = InMemoryReminderStore()
        let (result, _) = await call(store, "nope")
        #expect(result.isError)
        #expect(result.text == #"{"error":{"code":"unknown_tool","message":"Unknown tool 'nope'."}}"#)
    }

    @Test func unknownAndMistypedArgumentsAreRejected() async {
        let store = InMemoryReminderStore()
        let (unknown, _) = await call(store, "list_reminders", ["due_date": .string("2026-01-01")])
        #expect(unknown.isError && unknown.text.contains("Unknown argument(s): due_date"))
        let (typed, _) = await call(store, "list_reminders", ["limit": .string("10")])
        #expect(typed.isError && typed.text.contains("'limit' must be an integer"))
        let (range, _) = await call(store, "list_reminders", ["limit": .number(5000)])
        #expect(range.isError)
        let (frac, _) = await call(store, "create_reminder", ["list": .string("Masterarbeit"), "title": .string("x"), "priority": .number(1.5)])
        #expect(frac.isError)
        let (status, _) = await call(store, "list_reminders", ["status": .string("done")])
        #expect(status.isError)
    }

    @Test func listRemindersFiltersSortAndLimit() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "A", listId: "L-thesis", listTitle: "Masterarbeit", title: "Late", due: .date(year: 2027, month: 3, day: 1)))
        await store.seed(ReminderRecord(id: "B", listId: "L-thesis", listTitle: "Masterarbeit", title: "Early", notes: "find KEYWORD here", due: .date(year: 2027, month: 1, day: 10)))
        await store.seed(ReminderRecord(id: "C", listId: "L-thesis", listTitle: "Masterarbeit", title: "No date"))
        await store.seed(ReminderRecord(id: "D", listId: "L-private", listTitle: "Private", title: "Timed", due: .dateTime(Date(timeIntervalSince1970: 1_800_000_000))))
        await store.seed(ReminderRecord(id: "E", listId: "L-thesis", listTitle: "Masterarbeit", title: "Done", completed: true, completionDate: Date(timeIntervalSince1970: 5)))

        func ids(_ obj: [String: JSONValue]) -> [String] {
            guard case .array(let items)? = obj["reminders"] else { return [] }
            return items.compactMap { if case .object(let o) = $0, case .string(let id)? = o["id"] { return id } else { return nil } }
        }

        let (_, open) = await call(store, "list_reminders")
        #expect(ids(open) == ["B", "D", "A", "C"], "sorted by due date, undated last")

        let (_, thesis) = await call(store, "list_reminders", ["list": .string("Masterarbeit")])
        #expect(ids(thesis) == ["B", "A", "C"])

        let (_, window) = await call(store, "list_reminders", ["due_after": .string("2027-01-10"), "due_before": .string("2027-03-01")])
        #expect(ids(window) == ["B", "D"], "after is inclusive, before is exclusive, undated excluded")

        let (_, search) = await call(store, "list_reminders", ["search": .string("keyword")])
        #expect(ids(search) == ["B"])

        let (_, completed) = await call(store, "list_reminders", ["status": .string("completed")])
        #expect(ids(completed) == ["E"])

        let (_, all) = await call(store, "list_reminders", ["status": .string("all"), "limit": .number(2)])
        #expect(ids(all).count == 2)
        #expect(all["truncated"] == .bool(true))
        #expect(all["count"] == .number(2))
    }

    @Test func createUpdateAndClearFields() async {
        let store = InMemoryReminderStore()
        let (created, createdObj) = await call(store, "create_reminder", [
            "list": .string("Masterarbeit"), "title": .string("  Literature review  "), "notes": .string("n"),
            "due": .string("2027-01-31"), "priority": .number(9), "url": .string("https://example.com"),
        ])
        #expect(!created.isError)
        guard case .object(let r)? = createdObj["reminder"], case .string(let id)? = r["id"] else {
            Issue.record("bad create result \(created.text)")
            return
        }
        #expect(r["title"] == .string("Literature review"))
        #expect(r["due"] == .string("2027-01-31"))
        #expect(r["due_type"] == .string("date"))
        #expect(r["priority_label"] == .string("low"))

        let (updated, updatedObj) = await call(store, "update_reminder", [
            "id": .string(id), "due": .null, "notes": .null, "url": .null, "list": .string("Private"),
        ])
        #expect(!updated.isError)
        guard case .object(let u)? = updatedObj["reminder"] else { return }
        #expect(u["due"] == .null && u["notes"] == .null && u["url"] == .null)
        #expect(u["list"] == .object(["id": .string("L-private"), "title": .string("Private")]))
        #expect(u["title"] == .string("Literature review"), "omitted fields stay unchanged")

        let (empty, _) = await call(store, "update_reminder", ["id": .string(id)])
        #expect(empty.isError, "an update without fields is rejected")

        let (badURL, _) = await call(store, "create_reminder", ["list": .string("Masterarbeit"), "title": .string("x"), "url": .string("not a url")])
        #expect(badURL.isError)
        let (badTitle, _) = await call(store, "create_reminder", ["list": .string("Masterarbeit"), "title": .string("   ")])
        #expect(badTitle.isError)
        let (badDue, _) = await call(store, "create_reminder", ["list": .string("Masterarbeit"), "title": .string("x"), "due": .string("next friday")])
        #expect(badDue.isError && badDue.text.contains("ISO 8601"))
    }

    @Test func externalIdIsAcceptedAsFallback() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", externalId: "EXT-1", listId: "L-thesis", listTitle: "Masterarbeit", title: "t"))
        let (r, obj) = await call(store, "get_reminder", ["id": .string("EXT-1")])
        #expect(!r.isError)
        guard case .object(let rem)? = obj["reminder"] else { return }
        #expect(rem["id"] == .string("R1"))
    }

    // MARK: Schemas

    @Test func everyToolHasAStrictObjectSchema() throws {
        #expect(ToolCatalog.all.map(\.name) == ToolName.allCases.map(\.rawValue))
        for tool in ToolCatalog.all {
            guard case .object(let schema) = tool.inputSchema else {
                Issue.record("\(tool.name) schema is not an object")
                continue
            }
            #expect(schema["type"] == .string("object"))
            #expect(schema["additionalProperties"] == .bool(false))
            guard case .object(let props)? = schema["properties"], case .array(let required)? = schema["required"] else {
                Issue.record("\(tool.name) lacks properties/required")
                continue
            }
            for case .string(let key) in required {
                #expect(props[key] != nil, "\(tool.name): required key \(key) is not a property")
            }
            #expect(tool.readOnly == !ToolName(rawValue: tool.name)!.isWrite)
        }
        let delete = ToolCatalog.all.first { $0.name == "delete_reminder" }!
        #expect(delete.destructive)
    }

    @Test func schemaEncodesAsJSONSchema() throws {
        let get = ToolCatalog.all.first { $0.name == "get_reminder" }!
        let json = String(decoding: try ToolService.encoder.encode(get.inputSchema), as: UTF8.self)
        #expect(json.hasPrefix(#"{"additionalProperties":false,"properties":{"id":{"description":"#))
        #expect(json.hasSuffix(#""required":["id"],"type":"object"}"#))
    }

    @Test func selfTestPassesAgainstTheFakeStore() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "P1", listId: "L-private", listTitle: "Private", title: "untouched"))
        let lines = LockedLines()
        let ok = await SelfTest.run(service: ToolService(store: store, codec: utc)) { lines.append($0) }
        #expect(ok, "\(lines.all.joined(separator: "\n"))")
        #expect(await store.items.keys.sorted() == ["P1"], "only the test reminder was created and removed")
    }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
