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
    @Published var claudeCommand: String?
    @Published var output = ""
    @Published var busy = false

    let store = EventKitReminderStore()
    let agent = SMAppService.agent(plistName: AppIdentity.launchAgentPlistName)

    init() {
        authorization = EventKitReminderStore.currentAuthorization()
        settings = AppSettings.load(from: .standard)
        agentStatus = SMAppService.agent(plistName: AppIdentity.launchAgentPlistName).status
        claudeCommand = Self.readClaudeCommand()
        Task { await reloadLists() }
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
        claudeCommand = Self.readClaudeCommand()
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

    func isSelected(_ list: ListRecord) -> Bool {
        settings.allowedListIDs.contains(list.id)
    }

    func setSelected(_ list: ListRecord, _ selected: Bool) {
        var ids = Set(settings.allowedListIDs)
        if selected { ids.insert(list.id) } else { ids.remove(list.id) }
        settings.allowedListIDs = ids.sorted()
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
            } else {
                try agent.unregister()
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
        switch await AgentClient().ping() {
        case .success(let version):
            agentReachable = true
            output = "The background service answered (version \(version))."
        case .failure(let error):
            agentReachable = false
            output = "The background service did not answer: \(error.domain) \(error.code) "
                + "(\(error.localizedDescription)).\nStatus: \(ServiceStatus.current().description)\n"
                + "Try 'Re-register background service', then 'Collect diagnostics'."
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
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
    }

    // MARK: Claude Desktop

    static func readClaudeCommand() -> String? {
        ClaudeDesktopConfig.installedCommand(in: try? Data(contentsOf: ClaudeDesktopConfig.fileURL()))
    }

    var claudeConfiguredForThisApp: Bool {
        claudeCommand == executablePath
    }

    func addToClaudeDesktop() {
        editClaudeConfig { try ClaudeDesktopConfig.installing(into: $0, command: self.executablePath) }
        output = claudeConfiguredForThisApp
            ? "Added to Claude Desktop. Quit and reopen Claude to load it."
            : output
    }

    func removeFromClaudeDesktop() {
        editClaudeConfig { try ClaudeDesktopConfig.removing(from: $0) }
        if claudeCommand == nil { output = "Removed from Claude Desktop. Quit and reopen Claude." }
    }

    private func editClaudeConfig(_ transform: (Data?) throws -> Data) {
        let url = ClaudeDesktopConfig.fileURL()
        let fm = FileManager.default
        do {
            let existing = fm.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
            let updated = try transform(existing)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if existing != nil {
                let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let backup = url.deletingLastPathComponent()
                    .appendingPathComponent("claude_desktop_config.backup-\(stamp).json")
                try fm.copyItem(at: url, to: backup)
            }
            try updated.write(to: url, options: .atomic)
        } catch {
            output = "Could not update Claude Desktop's configuration: \(error)"
        }
        claudeCommand = Self.readClaudeCommand()
    }

    var configSnippet: String {
        ClaudeDesktopConfig.snippet(command: executablePath)
    }

    func copySnippet() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(configSnippet, forType: .string)
        output = "Configuration snippet copied to the clipboard."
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
