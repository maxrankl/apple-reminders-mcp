#if os(macOS)
import AppKit
import Foundation
import RemindersAgent
import RemindersCore
import RemindersEventKit
import ServiceManagement

/// State and actions behind the settings window.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var authorization: AuthorizationState
    @Published var lists: [ListRecord] = []
    @Published var settings: AppSettings {
        didSet { settings.save(to: .standard) }
    }
    @Published var agentStatus: SMAppService.Status
    @Published var agentReachable: Bool?
    @Published var configuredCommands: [MCPClient: String] = [:]
    @Published var selectedClient: MCPClient = .claudeDesktop
    @Published var output = ""
    @Published var busy = false
    /// Rows selected in the lists table (⌘-click / ⇧-click for several).
    @Published var selectedListIDs: Set<String> = []
    @Published var updateStatus: String?
    @Published var updatePage: URL?

    let store = EventKitReminderStore()
    let agent = SMAppService.agent(plistName: AppIdentity.launchAgentPlistName)

    init() {
        authorization = EventKitReminderStore.currentAuthorization()
        settings = AppSettings.load(from: .standard)
        agentStatus = SMAppService.agent(plistName: AppIdentity.launchAgentPlistName).status
        configuredCommands = Self.readConfiguredCommands()
        Task {
            await repairAgentRegistrationIfNeeded()
            await reloadLists()
        }
    }

    /// After the app was replaced by a new build, launchd may refuse to start the background
    /// service until it is registered again for that build. Do it once, automatically.
    func repairAgentRegistrationIfNeeded() async {
        guard agent.status == .enabled, AgentRegistration.isStale() else { return }
        Log.info("The app build changed since the background service was registered; registering it again.")
        await reregisterAgent()
        output = "Reminders MCP was updated, so the background service was registered again for "
            + "this version. Restart your AI app if it was open.\n\n" + output
    }

    // MARK: Paths

    /// The binary MCP clients should start (inside this app bundle).
    var executablePath: String {
        Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
    }

    var isInstalledInApplications: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/")
    }

    var isRunningFromAppBundle: Bool {
        Bundle.main.bundlePath.hasSuffix(".app")
    }

    // MARK: Refresh

    func refreshAll() async {
        authorization = EventKitReminderStore.currentAuthorization()
        agentStatus = agent.status
        refreshClients()
        await reloadLists()
    }

    func reloadLists() async {
        guard authorization == .fullAccess else {
            lists = []
            return
        }
        await store.prepareForCall()
        lists = ((try? await store.lists()) ?? [])
            .sorted { ($0.sourceTitle, $0.title.lowercased()) < ($1.sourceTitle, $1.title.lowercased()) }
        // Read-only used to be one global switch; turn it into per-list Read. Until this has
        // run (it needs the lists), the agent keeps honouring the old switch.
        if settings.readOnly, !lists.isEmpty {
            var migrated = settings
            migrated.migrateGlobalReadOnly(allListIDs: lists.map(\.id))
            settings = migrated
        }
    }

    // MARK: Reminders access

    func requestAccess() async {
        authorization = await store.requestAccess()
        await reloadLists()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Lists

    /// Lists sorted by account, then title, for the table.
    var sortedLists: [ListRecord] {
        lists.sorted {
            ($0.sourceTitle.lowercased(), $0.title.lowercased(), $0.id)
                < ($1.sourceTitle.lowercased(), $1.title.lowercased(), $1.id)
        }
    }

    /// The access MCP clients actually get: a list that Reminders itself doesn't let anyone
    /// change shows as Read, whatever is stored.
    func access(_ list: ListRecord) -> ListAccess {
        let stored = settings.access(for: list.id)
        return stored == .readWrite && !list.allowsModifications ? .read : stored
    }

    func setAccess(_ access: ListAccess, for ids: [String]) {
        settings.setAccess(access, for: ids, allListIDs: lists.map(\.id))
    }

    func isChecked(_ list: ListRecord) -> Bool { selectedListIDs.contains(list.id) }

    func setChecked(_ list: ListRecord, _ checked: Bool) {
        if checked { selectedListIDs.insert(list.id) } else { selectedListIDs.remove(list.id) }
    }

    /// State of the "select all" box: none, some or all lists checked.
    var allCheckedState: (all: Bool, some: Bool) {
        let ids = Set(lists.map(\.id))
        let checked = selectedListIDs.intersection(ids)
        return (!ids.isEmpty && checked.count == ids.count, !checked.isEmpty)
    }

    func toggleAllChecked() {
        selectedListIDs = allCheckedState.all ? [] : Set(lists.map(\.id))
    }

    func setAccessForSelection(_ access: ListAccess) {
        setAccess(access, for: sortedLists.map(\.id).filter { selectedListIDs.contains($0) })
    }

    // MARK: Updates

    /// The only network request in the project, made only when the user clicks
    /// "Check for updates": one anonymous HTTPS GET to GitHub's releases API.
    func checkForUpdates() async {
        updateStatus = "Checking…"
        updatePage = nil
        var request = URLRequest(
            url: UpdateCheck.latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Reminders-MCP/\(AppIdentity.version)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)  // no cookies or cache kept
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                updateStatus = status == 404 ? "No release has been published yet." : "GitHub answered with HTTP \(status)."
                return
            }
            let outcome = try UpdateCheck.evaluate(data, currentVersion: AppIdentity.version)
            if outcome.isNewer {
                updateStatus = "Version \(outcome.latestVersion) is available (you have \(AppIdentity.version))."
                updatePage = outcome.page
            } else {
                updateStatus = "You have the latest version (\(AppIdentity.version))."
            }
        } catch {
            updateStatus = "Could not check for updates: \(error.localizedDescription)"
        }
    }

    func openUpdatePage() {
        if let updatePage { _ = NSWorkspace.shared.open(updatePage) }
    }

    /// Selected ids that no longer exist (e.g. a list was deleted on the iPhone).
    var staleSelections: Int {
        let existing = Set(lists.map(\.id))
        return settings.allowedListIDs.filter { !existing.contains($0) }.count
    }

    // MARK: Background service

    var agentEnabled: Bool {
        agentStatus == .enabled || agentStatus == .requiresApproval
    }

    var agentStatusText: String {
        switch agentStatus {
        case .enabled: return "On. macOS starts the service when an MCP client connects."
        case .requiresApproval:
            return "Waiting for your approval in System Settings > General > Login Items & Extensions."
        case .notRegistered: return "Off. MCP clients cannot reach your reminders."
        case .notFound: return "Not available: run the app from its .app bundle (ideally in /Applications)."
        @unknown default: return "Unknown state."
        }
    }

    func setAgentEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try agent.register()
                AgentRegistration.markRegistered()
            } else {
                try agent.unregister()
                AgentRegistration.forget()
            }
        } catch {
            output = "Could not change the background service: \(error.localizedDescription)"
        }
        agentStatus = agent.status
        if agentStatus == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func testConnection() async {
        busy = true
        defer { busy = false }
        if case .success(let version) = await AgentClient().ping() {
            agentReachable = true
            output = "The background service answered (version \(version))."
            return
        }
        // A common cause is a registration left over from an older build: register again once
        // and retry before reporting a failure.
        await reregisterAgent()
        let repairLog = output
        switch await AgentClient().ping() {
        case .success(let version):
            agentReachable = true
            output = "The background service didn't answer at first, so it was registered again. "
                + "It answers now (version \(version)). Restart your AI app.\n\n" + repairLog
        case .failure(let error):
            agentReachable = false
            output = "The background service did not answer, even after registering it again: "
                + "\(error.domain) \(error.code) (\(error.localizedDescription)).\n"
                + "Status: \(ServiceStatus.current().description)\n"
                + "Check System Settings > General > Login Items & Extensions, then click 'Collect "
                + "diagnostics' and attach the output to a bug report.\n\n" + repairLog
        }
    }

    /// Unregisters and registers the agent again. Fixes a registration that still points to
    /// an older copy or location of the app.
    func reregisterAgent() async {
        busy = true
        defer { busy = false }
        var log: [String] = []
        do {
            try await agent.unregister()
            log.append("Unregistered the background service.")
        } catch {
            log.append("Unregister: \(error.localizedDescription) (ignored)")
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        do {
            try agent.register()
            AgentRegistration.markRegistered()
            log.append("Registered the background service again.")
        } catch {
            log.append("Register failed: \((error as NSError).domain) \((error as NSError).code) (\(error.localizedDescription))")
        }
        agentStatus = agent.status
        log.append("Status: \(ServiceStatus.current().description)")
        if agentStatus == .requiresApproval {
            log.append("Allow 'Reminders MCP' in System Settings > General > Login Items & Extensions, then click Test connection.")
            SMAppService.openSystemSettingsLoginItems()
        }
        output = log.joined(separator: "\n")
    }

    func collectDiagnostics() async {
        busy = true
        defer { busy = false }
        output = "Collecting diagnostics…"
        output = await Diagnostics.collect()
        agentStatus = agent.status
    }

    func copyOutput() {
        copyToClipboard(output)
    }

    // MARK: MCP clients

    enum ClientState: Equatable {
        /// Set up with a Terminal command or by hand; the app cannot check it.
        case manual
        /// The client's config folder does not exist, so it is probably not installed.
        case notInstalled
        case notConfigured
        case configured
        /// Configured, but for a different copy of the app.
        case otherCopy(String)
    }

    static let home = FileManager.default.homeDirectoryForCurrentUser

    static func readConfiguredCommands() -> [MCPClient: String] {
        var result: [MCPClient: String] = [:]
        for client in MCPClient.allCases {
            guard let url = client.configURL(home: home) else { continue }
            if let command = MCPClientConfig.installedCommand(client, in: try? Data(contentsOf: url)) {
                result[client] = command
            }
        }
        return result
    }

    func refreshClients() {
        configuredCommands = Self.readConfiguredCommands()
    }

    func state(of client: MCPClient) -> ClientState {
        guard let url = client.configURL(home: Self.home) else { return .manual }
        if let command = configuredCommands[client] {
            return command == executablePath ? .configured : .otherCopy(command)
        }
        let folder = url.deletingLastPathComponent().path
        if !client.createsMissingFolder && !FileManager.default.fileExists(atPath: folder) {
            return .notInstalled
        }
        return .notConfigured
    }

    /// Clients whose config already points to this app, for the summary line.
    var configuredClients: [MCPClient] {
        MCPClient.allCases.filter { state(of: $0) == .configured }
    }

    func addServer(to client: MCPClient) {
        if editConfig(of: client, { try MCPClientConfig.installing(client, into: $0, executable: self.executablePath) }) {
            output = "Added Reminders MCP to \(client.displayName). Restart \(client.displayName) (or reload its MCP servers) to load it."
        }
    }

    func removeServer(from client: MCPClient) {
        if editConfig(of: client, { try MCPClientConfig.removing(client, from: $0) }) {
            output = "Removed Reminders MCP from \(client.displayName). Restart it to unload the server."
        }
    }

    /// Writes the client's config file after making a backup copy next to it.
    @discardableResult
    private func editConfig(of client: MCPClient, _ transform: (Data?) throws -> Data) -> Bool {
        guard let url = client.configURL(home: Self.home) else { return false }
        let fm = FileManager.default
        defer { refreshClients() }
        do {
            let existing = fm.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
            let updated = try transform(existing)
            if updated == existing { return true }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if existing != nil {
                let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let name = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
                let backup = url.deletingLastPathComponent().appendingPathComponent("\(name).backup-\(stamp)\(ext)")
                try fm.copyItem(at: url, to: backup)
            }
            try updated.write(to: url, options: .atomic)
            return true
        } catch {
            output = "Could not update the configuration of \(client.displayName) (\(url.path)): \(error)"
            return false
        }
    }

    func snippet(for client: MCPClient) -> String {
        client.snippet(executable: executablePath)
    }

    func terminalCommand(for client: MCPClient) -> String? {
        client.terminalCommand(executable: executablePath)
    }

    func copySnippet(for client: MCPClient) {
        copyToClipboard(snippet(for: client))
        output = "Configuration for \(client.displayName) copied to the clipboard."
    }

    func copyTerminalCommand(for client: MCPClient) {
        guard let command = terminalCommand(for: client) else { return }
        copyToClipboard(command)
        output = "Command copied. Paste it into Terminal and press Return."
    }

    func revealConfig(of client: MCPClient) {
        guard let url = client.configURL(home: Self.home) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func openDocumentation(for client: MCPClient) {
        if let link = client.documentationURL, let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Diagnostics

    func runSelfTest() async {
        busy = true
        defer { busy = false }
        output = "Running the self-test in the list \(SelfTest.listName)…\n"
        let lines = LineCollector()
        var createdList = false
        var createdListID: String?
        do {
            let result = try await store.ensureTestList()
            createdList = result.created
            createdListID = result.list.id
            if createdList { lines.append("Created the temporary list \(SelfTest.listName).") }
            let ok = await SelfTest.run(service: ToolService(store: store)) { lines.append($0) }
            lines.append(ok ? "Self-test passed." : "Self-test FAILED.")
        } catch {
            lines.append("Self-test could not start: \(error)")
        }
        if createdList, let createdListID {
            _ = try? await store.removeTestList(id: createdListID)
            lines.append("Removed the temporary list \(SelfTest.listName).")
        }
        output += lines.text
        await reloadLists()
    }

    func runFeatureProbe() async {
        busy = true
        defer { busy = false }
        output = "Checking which reminder features EventKit exposes…\n"
        output += (await store.featureProbe()).joined(separator: "\n")
        await reloadLists()
    }
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return lines.joined(separator: "\n") }
}
#endif
