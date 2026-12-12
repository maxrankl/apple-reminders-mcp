import Foundation
import Testing

@testable import RemindersCore

@Suite("Configuration, allowlist and read-only enforcement")
struct SafetyTests {
    // MARK: Environment parsing

    @Test func environmentDefaults() {
        let env = EnvironmentConfig.from([:])
        #expect(env.allowedListTitles == nil)
        #expect(env.readOnly == nil)
        #expect(env.allowDelete == nil)
        let config = ServerConfig.effective(environment: env, app: nil)
        #expect(config == ServerConfig())
    }

    @Test func environmentListsAreTrimmedAndSplit() {
        let env = EnvironmentConfig.from(["REMINDERS_MCP_LISTS": " Masterarbeit ,Einkauf,, "])
        #expect(env.allowedListTitles == ["Masterarbeit", "Einkauf"])
    }

    @Test func emptyListVariableFailsClosed() {
        let env = EnvironmentConfig.from(["REMINDERS_MCP_LISTS": " , "])
        #expect(env.allowedListTitles == [])
        #expect(!env.warnings.isEmpty)
        let policy = AccessPolicy(config: .effective(environment: env, app: nil))
        #expect(!policy.isListAllowed(id: "x", title: "Masterarbeit"))
    }

    @Test func flagParsing() {
        #expect(EnvironmentConfig.from(["REMINDERS_MCP_READONLY": "1"]).readOnly == true)
        #expect(EnvironmentConfig.from(["REMINDERS_MCP_READONLY": "TRUE"]).readOnly == true)
        #expect(EnvironmentConfig.from(["REMINDERS_MCP_READONLY": "0"]).readOnly == false)
        #expect(EnvironmentConfig.from(["REMINDERS_MCP_READONLY": "maybe"]).readOnly == true)  // fail safe
        #expect(EnvironmentConfig.from(["REMINDERS_MCP_ALLOW_DELETE": "maybe"]).allowDelete == nil)
        #expect(EnvironmentConfig.from(["REMINDERS_MCP_ALLOW_DELETE": "yes"]).allowDelete == true)
    }

    // MARK: Combining environment and app settings

    @Test func stricterSettingWins() {
        let app = AppSettings(restrictLists: true, allowedListIDs: ["L-thesis"], readOnly: false, allowDelete: true)
        let env = EnvironmentConfig(allowedListTitles: ["Masterarbeit", "Private"], readOnly: true)
        let config = ServerConfig.effective(environment: env, app: app)
        #expect(config.readOnly)
        #expect(!config.allowDelete, "read-only always disables delete")
        let policy = AccessPolicy(config: config)
        #expect(policy.isListAllowed(id: "L-thesis", title: "Masterarbeit"))
        #expect(!policy.isListAllowed(id: "L-private", title: "Private"), "not selected in the app")
    }

    @Test func deleteCanBeForcedOffByEnvironment() {
        let app = AppSettings(restrictLists: false, allowedListIDs: [], readOnly: false, allowDelete: true)
        #expect(ServerConfig.effective(environment: .init(), app: app).allowDelete)
        #expect(!ServerConfig.effective(environment: .init(allowDelete: false), app: app).allowDelete)
        #expect(ServerConfig.effective(environment: .init(allowDelete: true), app: nil).allowDelete)
    }

    /// The environment comes from whoever starts the bridge (any local process can), so it
    /// must never widen what the app allows.
    @Test func environmentCannotEnableDeleteWhenAppDisallowsIt() {
        let app = AppSettings(restrictLists: false, allowedListIDs: [], readOnly: false, allowDelete: false)
        #expect(!ServerConfig.effective(environment: .init(allowDelete: true), app: app).allowDelete)
        #expect(!ServerConfig.effective(environment: .init(allowDelete: true), app: .initial).allowDelete)
        let readOnlyApp = AppSettings(restrictLists: false, allowedListIDs: [], readOnly: true, allowDelete: true)
        let config = ServerConfig.effective(environment: .init(readOnly: false, allowDelete: true), app: readOnlyApp)
        #expect(config.readOnly, "the environment cannot lift the app's read-only mode")
        #expect(!config.allowDelete)
    }

    @Test func initialAppSettingsExposeNoList() {
        let config = ServerConfig.effective(environment: .init(), app: .initial)
        #expect(config.allowedListIDs == [])
        #expect(!AccessPolicy(config: config).isListAllowed(id: "L-thesis", title: "Masterarbeit"))
    }

    @Test func appSettingsRoundTripThroughUserDefaults() throws {
        let suite = "reminders-mcp-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings.load(from: defaults) == .initial)
        let custom = AppSettings(restrictLists: true, allowedListIDs: ["a", "b"], readOnly: true, allowDelete: false)
        custom.save(to: defaults)
        #expect(AppSettings.load(from: defaults) == custom)
    }

    // MARK: List resolution

    let lists = InMemoryReminderStore.defaultLists

    @Test func resolveByTitleIdAndCase() throws {
        let policy = AccessPolicy(config: ServerConfig())
        #expect(try policy.resolveList("Masterarbeit", in: lists).id == "L-thesis")
        #expect(try policy.resolveList("L-private", in: lists).title == "Private")
        #expect(try policy.resolveList("masterarbeit", in: lists).id == "L-thesis")
    }

    @Test func resolveRejectsListsOutsideAllowlistEvenById() {
        let policy = AccessPolicy(config: ServerConfig(allowedListTitles: ["Masterarbeit"]))
        #expect(throws: ToolError(.listNotAllowed, "The list 'L-private' is not among the lists this server may access.")) {
            try policy.resolveList("L-private", in: lists)
        }
        #expect(throws: ToolError.self) { try policy.resolveList("Private", in: lists) }
    }

    @Test func ambiguousTitlesNeedAnId() {
        let dupes = lists + [
            ListRecord(id: "L-thesis-2", title: "Masterarbeit", sourceTitle: "Local", sourceType: "local", allowsModifications: true)
        ]
        let policy = AccessPolicy(config: ServerConfig())
        do {
            _ = try policy.resolveList("Masterarbeit", in: dupes)
            Issue.record("expected an error")
        } catch let error as ToolError {
            #expect(error.code == .ambiguousList)
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect((try? policy.resolveList("L-thesis-2", in: dupes))?.sourceTitle == "Local")
    }

    // MARK: Enforcement through the tool service

    func run(_ name: String, _ args: [String: JSONValue], config: ServerConfig, store: InMemoryReminderStore) async -> (ToolResult, [String: JSONValue]) {
        let service = ToolService(store: store, codec: DateCodec(timeZone: TimeZone(identifier: "UTC")!))
        let result = await service.call(name: name, arguments: args, config: config)
        return (result, (try? JSONValue.decodeObject(from: result.json)) ?? [:])
    }

    func code(_ obj: [String: JSONValue]) -> String? {
        if case .object(let e)? = obj["error"], case .string(let c)? = e["code"] { return c }
        return nil
    }

    @Test(arguments: ["create_reminder", "create_reminders", "update_reminder", "set_completed", "delete_reminder"])
    func readOnlyBlocksEveryWriteTool(_ tool: String) async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Write intro"))
        let args: [String: JSONValue] = [
            "list": .string("Masterarbeit"), "title": .string("x"), "id": .string("R1"),
            "completed": .bool(true), "confirm_title": .string("Write intro"),
        ]
        let (result, obj) = await run(tool, args, config: ServerConfig(readOnly: true, allowDelete: true), store: store)
        #expect(result.isError)
        #expect(code(obj) == "read_only")
        #expect(await store.items["R1"]?.title == "Write intro")
        #expect(await store.items.count == 1)
    }

    @Test func readOnlyStillAllowsReads() async {
        let store = InMemoryReminderStore()
        let (result, _) = await run("list_reminders", [:], config: ServerConfig(readOnly: true), store: store)
        #expect(!result.isError)
    }

    @Test func remindersOutsideAllowlistAreInvisible() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Thesis task"))
        await store.seed(ReminderRecord(id: "R2", externalId: "EXT2", listId: "L-private", listTitle: "Private", title: "Secret"))
        let config = ServerConfig(allowedListTitles: ["Masterarbeit"], allowDelete: true)

        let (all, allObj) = await run("list_reminders", [:], config: config, store: store)
        #expect(!all.isError)
        #expect(allObj["count"] == .number(1))
        #expect(!all.text.contains("Secret"))

        let (lists, _) = await run("list_lists", [:], config: config, store: store)
        #expect(!lists.text.contains("Private"))

        for args: [String: JSONValue] in [["id": .string("R2")], ["id": .string("EXT2")]] {
            let (got, gotObj) = await run("get_reminder", args, config: config, store: store)
            #expect(got.isError)
            #expect(code(gotObj) == "not_found")
        }

        let (completed, completedObj) = await run("set_completed", ["id": .string("R2"), "completed": .bool(true)], config: config, store: store)
        #expect(completed.isError && code(completedObj) == "not_found")
        let (deleted, _) = await run("delete_reminder", ["id": .string("R2"), "confirm_title": .string("Secret")], config: config, store: store)
        #expect(deleted.isError)
        #expect(await store.items["R2"] != nil)

        let (moved, movedObj) = await run("update_reminder", ["id": .string("R1"), "list": .string("Private")], config: config, store: store)
        #expect(moved.isError && code(movedObj) == "list_not_allowed")
        #expect(await store.items["R1"]?.listId == "L-thesis")

        let (created, createdObj) = await run("create_reminder", ["list": .string("Private"), "title": .string("x")], config: config, store: store)
        #expect(created.isError && code(createdObj) == "list_not_allowed")
    }

    @Test func dangerousURLSchemesAreRejected() async {
        let store = InMemoryReminderStore()
        for url in ["file:///etc/passwd", "javascript:alert(1)", "DATA:text/html,x", "applescript://com.apple.scripteditor?action=new"] {
            let (result, obj) = await run(
                "create_reminder", ["list": .string("Masterarbeit"), "title": .string("x"), "url": .string(url)],
                config: ServerConfig(), store: store)
            #expect(result.isError && code(obj) == "invalid_argument", "\(url) must be rejected")
        }
        let (ok, _) = await run(
            "create_reminder", ["list": .string("Masterarbeit"), "title": .string("x"), "url": .string("https://example.com")],
            config: ServerConfig(), store: store)
        #expect(!ok.isError)
    }

    @Test func deleteRequiresSwitchAndExactTitle() async {
        let store = InMemoryReminderStore()
        await store.seed(ReminderRecord(id: "R1", listId: "L-thesis", listTitle: "Masterarbeit", title: "Draft chapter 2"))

        let (off, offObj) = await run("delete_reminder", ["id": .string("R1"), "confirm_title": .string("Draft chapter 2")], config: ServerConfig(), store: store)
        #expect(off.isError && code(offObj) == "delete_disabled")

        let on = ServerConfig(allowDelete: true)
        for wrong in ["draft chapter 2", "Draft chapter 2 ", "Draft"] {
            let (r, obj) = await run("delete_reminder", ["id": .string("R1"), "confirm_title": .string(wrong)], config: on, store: store)
            #expect(r.isError && code(obj) == "confirmation_mismatch")
        }
        #expect(await store.items["R1"] != nil)

        let (ok, okObj) = await run("delete_reminder", ["id": .string("R1"), "confirm_title": .string("Draft chapter 2")], config: on, store: store)
        #expect(!ok.isError)
        #expect(okObj["deleted"] == .bool(true))
        #expect(await store.items["R1"] == nil)
    }

    @Test func readOnlyListsCannotBeModified() async {
        let store = InMemoryReminderStore()
        let (r, obj) = await run("create_reminder", ["list": .string("Shared"), "title": .string("x")], config: ServerConfig(), store: store)
        #expect(r.isError && code(obj) == "list_not_writable")
    }

    // MARK: Authorization

    @Test func deniedAccessNamesSystemSettings() async {
        for status in [AuthorizationState.denied, .restricted, .writeOnly] {
            let store = InMemoryReminderStore(status: status)
            let (r, obj) = await run("list_lists", [:], config: ServerConfig(), store: store)
            #expect(r.isError && code(obj) == "access_denied")
            #expect(r.text.contains("System Settings > Privacy & Security > Reminders"))
        }
    }

    @Test func undeterminedAccessIsRequestedOnce() async {
        let store = InMemoryReminderStore(status: .notDetermined, statusAfterRequest: .fullAccess)
        let (r, _) = await run("list_lists", [:], config: ServerConfig(), store: store)
        #expect(!r.isError)
        let (r2, _) = await run("list_lists", [:], config: ServerConfig(), store: store)
        #expect(!r2.isError)
        #expect(await store.requestCount == 1)
    }

    @Test func storeIsRefreshedBeforeEveryCall() async {
        let store = InMemoryReminderStore()
        _ = await run("list_lists", [:], config: ServerConfig(), store: store)
        _ = await run("list_reminders", [:], config: ServerConfig(), store: store)
        #expect(await store.prepareCount == 2)
    }
}
