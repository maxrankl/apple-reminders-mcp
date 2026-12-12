import Foundation

/// Adapter that runs tool calls in-process, combining the caller's environment with the
/// app settings (if any).
public struct LocalToolBackend: ToolBackend {
    public let service: ToolService
    public let appSettings: @Sendable () -> AppSettings?

    public init(service: ToolService, appSettings: @escaping @Sendable () -> AppSettings?) {
        self.service = service
        self.appSettings = appSettings
    }

    public func call(name: String, arguments: [String: JSONValue], environment: EnvironmentConfig) async
        -> ToolResult
    {
        let config = ServerConfig.effective(environment: environment, app: appSettings())
        return await service.call(name: name, arguments: arguments, config: config)
    }
}

/// End-to-end test of every tool against the throwaway list `MCP-Test`:
/// create → get → update → search → complete → reopen → delete, plus the safety checks.
///
/// The test runs with an allowlist that contains only `MCP-Test`, so it cannot touch any
/// real list even if something goes wrong. Creating and removing the list itself is done
/// by the caller (it needs EventKit, see `RemindersEventKit.TestListManager`).
public enum SelfTest {
    public static let listName = "MCP-Test"

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// Runs all steps. Returns true on success. `log` receives one line per step.
    public static func run(service: ToolService, log: @Sendable (String) -> Void) async -> Bool {
        let marker = "MCP self-test \(UUID().uuidString.prefix(8))"
        let sandbox = ServerConfig(allowedListTitles: [listName], allowDelete: true)
        var createdId: String?
        var batchIds: [String: String] = [:]  // id → title, for cleanup

        func call(_ name: String, _ args: [String: JSONValue], config: ServerConfig = sandbox)
            async -> (ToolResult, [String: JSONValue])
        {
            let result = await service.call(name: name, arguments: args, config: config)
            let object = (try? JSONValue.decodeObject(from: result.json)) ?? [:]
            return (result, object)
        }

        func expect(_ condition: Bool, _ step: String, _ detail: @autoclosure () -> String = "") throws {
            if condition {
                log("PASS  \(step)")
            } else {
                let extra = detail()
                log("FAIL  \(step)\(extra.isEmpty ? "" : ": \(extra)")")
                throw Failure(description: step)
            }
        }

        func reminder(_ object: [String: JSONValue]) -> [String: JSONValue] {
            if case .object(let r)? = object["reminder"] { return r }
            return [:]
        }

        func errorCode(_ object: [String: JSONValue]) -> String? {
            if case .object(let e)? = object["error"], case .string(let code)? = e["code"] { return code }
            return nil
        }

        do {
            // 1. The test list is visible, nothing else is.
            let (listsResult, lists) = await call("list_lists", [:])
            var titles: [String] = []
            if case .array(let items)? = lists["lists"] {
                for case .object(let item) in items {
                    if case .string(let t)? = item["title"] { titles.append(t) }
                }
            }
            try expect(
                !listsResult.isError && titles.contains(listName), "list_lists shows \(listName)",
                listsResult.text)
            try expect(titles.allSatisfy { $0 == listName }, "allowlist hides every other list", "\(titles)")

            // 2. Create with a date-only due date.
            let (created, createdObj) = await call(
                "create_reminder",
                [
                    "list": .string(listName), "title": .string(marker), "notes": .string("created by self-test"),
                    "due": .string("2031-01-15"), "priority": .number(5),
                    "url": .string("https://example.com/self-test"),
                ])
            let r1 = reminder(createdObj)
            try expect(!created.isError, "create_reminder", created.text)
            guard case .string(let id)? = r1["id"] else { throw Failure(description: "no id returned") }
            createdId = id
            try expect(
                r1["due"] == .string("2031-01-15") && r1["due_type"] == .string("date"),
                "date-only due date round-trips without a time", created.text)
            try expect(r1["priority"] == .number(5), "priority saved", created.text)

            // 3. Get.
            let (got, gotObj) = await call("get_reminder", ["id": .string(id)])
            try expect(!got.isError && reminder(gotObj)["title"] == .string(marker), "get_reminder", got.text)

            // 4. Update: new title, date-time due date, clear notes.
            let newTitle = marker + " (updated)"
            let (updated, updatedObj) = await call(
                "update_reminder",
                [
                    "id": .string(id), "title": .string(newTitle), "due": .string("2031-01-16T09:30:00Z"),
                    "notes": .null,
                ])
            let r2 = reminder(updatedObj)
            try expect(!updated.isError && r2["title"] == .string(newTitle), "update_reminder title", updated.text)
            try expect(r2["due_type"] == .string("date_time"), "due date with time saved", updated.text)
            try expect(r2["notes"] == .null, "notes cleared with null", updated.text)
            try expect(
                r2["alert_minutes_before"] == .number(0), "a due time gets a notification at that time",
                updated.text)
            let (alerted, alertedObj) = await call(
                "update_reminder", ["id": .string(id), "alert_minutes_before": .number(30)])
            try expect(
                !alerted.isError && reminder(alertedObj)["alert_minutes_before"] == .number(30),
                "alert 30 minutes before the due time", alerted.text)

            // 5. Search.
            let (found, foundObj) = await call(
                "list_reminders", ["list": .string(listName), "search": .string(String(marker.suffix(8)))])
            try expect(!found.isError && foundObj["count"] == .number(1), "list_reminders search", found.text)

            // 6. Complete, then list completed.
            let (done, doneObj) = await call("set_completed", ["id": .string(id), "completed": .bool(true)])
            try expect(!done.isError && reminder(doneObj)["completed"] == .bool(true), "set_completed true", done.text)
            let (completedList, completedObj) = await call(
                "list_reminders", ["list": .string(listName), "status": .string("completed")])
            var completedIds: [String] = []
            if case .array(let items)? = completedObj["reminders"] {
                for case .object(let item) in items {
                    if case .string(let rid)? = item["id"] { completedIds.append(rid) }
                }
            }
            try expect(completedIds.contains(id), "completed reminder listed under status=completed", completedList.text)

            // 7. Reopen.
            let (reopened, reopenedObj) = await call("set_completed", ["id": .string(id), "completed": .bool(false)])
            try expect(
                !reopened.isError && reminder(reopenedObj)["completed"] == .bool(false), "set_completed false",
                reopened.text)

            // 7b. Repeat weekly, then see what completing does to a repeating reminder.
            let (repeating, repeatingObj) = await call(
                "update_reminder",
                [
                    "id": .string(id),
                    "recurrence": .object([
                        "frequency": .string("weekly"), "days_of_week": .array([.string("mon"), .string("thu")]),
                    ]),
                ])
            var rule: [String: JSONValue] = [:]
            if case .object(let r)? = reminder(repeatingObj)["recurrence_rule"] { rule = r }
            try expect(
                !repeating.isError && rule["days_of_week"] == .array([.string("mon"), .string("thu")]),
                "recurrence saved (weekly on Mon, Thu)", repeating.text)
            let dueBefore = reminder(repeatingObj)["due"]
            let (repeatDone, repeatDoneObj) = await call("set_completed", ["id": .string(id), "completed": .bool(true)])
            let after = reminder(repeatDoneObj)
            try expect(!repeatDone.isError, "set_completed on a repeating reminder", repeatDone.text)
            if after["completed"] == .bool(false) && after["due"] != dueBefore {
                log("INFO  completing a repeating reminder moved it to its next date (\(after["due"].map { "\($0)" } ?? "?"))")
            } else {
                log("INFO  completing a repeating reminder marked it completed; the series did not advance")
            }
            let (_, plainObj) = await call(
                "update_reminder", ["id": .string(id), "recurrence": .null])
            try expect(reminder(plainObj)["recurrence"] == .null, "recurrence removed with null")
            _ = await call("set_completed", ["id": .string(id), "completed": .bool(false)])

            // 7c. Batch: create two, complete both in one call.
            let (batch, batchObj) = await call(
                "create_reminders",
                [
                    "reminders": .array([
                        .object(["list": .string(listName), "title": .string(marker + " batch A")]),
                        .object(["list": .string(listName), "title": .string(marker + " batch B")]),
                    ])
                ])
            if case .array(let items)? = batchObj["reminders"] {
                for case .object(let item) in items {
                    if case .string(let bid)? = item["id"], case .string(let btitle)? = item["title"] {
                        batchIds[bid] = btitle
                    }
                }
            }
            try expect(!batch.isError && batchIds.count == 2, "create_reminders creates two", batch.text)
            let (batchDone, batchDoneObj) = await call(
                "set_completed", ["ids": .array(batchIds.keys.map { .string($0) }), "completed": .bool(true)])
            try expect(
                !batchDone.isError && batchDoneObj["count"] == .number(2), "set_completed with ids", batchDone.text)
            for (bid, btitle) in batchIds {
                let (gone, _) = await call("delete_reminder", ["id": .string(bid), "confirm_title": .string(btitle)])
                try expect(!gone.isError, "delete batch reminder", gone.text)
                batchIds[bid] = nil
            }

            // 8. Safety: read-only blocks writes, delete needs the switch, title must match.
            var readOnly = sandbox
            readOnly.readOnly = true
            let (blocked, blockedObj) = await call("update_reminder", ["id": .string(id), "title": .string("x")], config: readOnly)
            try expect(blocked.isError && errorCode(blockedObj) == "read_only", "read-only mode rejects writes", blocked.text)

            var noDelete = sandbox
            noDelete.allowDelete = false
            let (refused, refusedObj) = await call(
                "delete_reminder", ["id": .string(id), "confirm_title": .string(newTitle)], config: noDelete)
            try expect(
                refused.isError && errorCode(refusedObj) == "delete_disabled", "delete is off by default", refused.text)

            let (mismatch, mismatchObj) = await call(
                "delete_reminder", ["id": .string(id), "confirm_title": .string(marker)])
            try expect(
                mismatch.isError && errorCode(mismatchObj) == "confirmation_mismatch",
                "delete refuses a non-matching confirm_title", mismatch.text)

            // 9. Delete.
            let (deleted, _) = await call("delete_reminder", ["id": .string(id), "confirm_title": .string(newTitle)])
            try expect(!deleted.isError, "delete_reminder", deleted.text)
            createdId = nil
            let (gone, goneObj) = await call("get_reminder", ["id": .string(id)])
            try expect(gone.isError && errorCode(goneObj) == "not_found", "deleted reminder is gone", gone.text)

            log("All self-test steps passed.")
            return true
        } catch {
            for leftover in [createdId].compactMap({ $0 }) + Array(batchIds.keys) {
                _ = try? await service.store.delete(id: leftover)
                log("Cleaned up a test reminder.")
            }
            log("Self-test failed: \(error)")
            return false
        }
    }
}
