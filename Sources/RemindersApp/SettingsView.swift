#if os(macOS)
import AppKit
import RemindersCore
import SwiftUI

/// Entry point for the settings window (used when the app is opened normally).
public enum SettingsAppLauncher {
    public static func run() {
        RemindersSettingsApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct RemindersSettingsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = SettingsModel()

    var body: some Scene {
        WindowGroup("Reminders MCP") {
            SettingsView()
                .environmentObject(model)
                .frame(minWidth: 580, idealWidth: 620, minHeight: 640, idealHeight: 760)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        Form {
            if !model.isRunningFromAppBundle || !model.isInstalledInApplications {
                Section {
                    Label(
                        "Move Reminders MCP.app to the Applications folder and open it from there before "
                            + "connecting Claude. The Claude configuration points to the app's location.",
                        systemImage: "exclamationmark.triangle")
                }
            }
            accessSection
            listsSection
            permissionsSection
            connectionSection
            claudeSection
            diagnosticsSection
            Section {
                Text(
                    "Reminders MCP makes no network connections and opens no ports. MCP clients talk to it "
                        + "through standard input/output; the background service is reached through local "
                        + "macOS IPC. Whatever a tool returns is passed to the MCP client (for example "
                        + "Claude, which sends it to its model in the cloud), so only allow the lists you "
                        + "are comfortable sharing."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .disabled(model.busy)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshAll() }
        }
    }

    // MARK: Sections

    private var accessSection: some View {
        Section("Reminders access") {
            HStack {
                Image(systemName: model.authorization == .fullAccess ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundStyle(model.authorization == .fullAccess ? .green : .orange)
                Text(accessText)
                Spacer()
                if model.authorization == .notDetermined {
                    Button("Grant access…") { Task { await model.requestAccess() } }
                } else if model.authorization != .fullAccess {
                    Button("Open Privacy Settings") { model.openPrivacySettings() }
                }
            }
        }
    }

    private var accessText: String {
        switch model.authorization {
        case .fullAccess: return "Full access granted."
        case .notDetermined: return "Not granted yet."
        case .denied:
            return "Denied. Allow Reminders MCP in System Settings > Privacy & Security > Reminders."
        case .restricted: return "Restricted by a device policy."
        case .writeOnly: return "Only write access was granted; full access is needed."
        case .unknown: return "Unknown state."
        }
    }

    private var listsSection: some View {
        Section("Lists MCP clients may access") {
            Toggle("Only allow the selected lists", isOn: $model.settings.restrictLists)
            if model.authorization != .fullAccess {
                Text("Grant access to see your lists.").foregroundStyle(.secondary)
            } else if model.lists.isEmpty {
                Text("No reminder lists found.").foregroundStyle(.secondary)
            } else {
                ForEach(groupedLists, id: \.0) { source, lists in
                    Text(source.isEmpty ? "Lists" : source).font(.headline)
                    ForEach(lists, id: \.id) { list in
                        Toggle(
                            isOn: Binding(
                                get: { !model.settings.restrictLists || model.isSelected(list) },
                                set: { model.setSelected(list, $0) })
                        ) {
                            HStack {
                                Text(list.title)
                                if !list.allowsModifications {
                                    Text("read-only").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(!model.settings.restrictLists)
                    }
                }
                if model.settings.restrictLists && model.settings.allowedListIDs.isEmpty {
                    Text("No list is selected, so MCP clients cannot see any reminders.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if model.staleSelections > 0 {
                    Text("\(model.staleSelections) selected list(s) no longer exist and are ignored.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var groupedLists: [(String, [ListRecord])] {
        Dictionary(grouping: model.lists, by: \.sourceTitle)
            .map { ($0.key, $0.value) }
            .sorted { $0.0 < $1.0 }
    }

    private var permissionsSection: some View {
        Section("What MCP clients may do") {
            Toggle("Read-only (no creating, editing, completing or deleting)", isOn: $model.settings.readOnly)
            Toggle("Allow deleting reminders", isOn: $model.settings.allowDelete)
                .disabled(model.settings.readOnly)
            Text("Deleting always requires the exact reminder title as confirmation.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var connectionSection: some View {
        Section("Background service") {
            Toggle(
                "Allow MCP clients to connect",
                isOn: Binding(get: { model.agentEnabled }, set: { model.setAgentEnabled($0) }))
            Text(model.agentStatusText).font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Test connection") { Task { await model.testConnection() } }
                    .disabled(!model.agentEnabled)
                Button("Re-register background service") { Task { await model.reregisterAgent() } }
                if model.agentStatus == .requiresApproval {
                    Button("Open Login Items Settings") { model.openLoginItems() }
                }
            }
        }
    }

    private var claudeSection: some View {
        Section("Claude Desktop") {
            if model.claudeConfiguredForThisApp {
                Label("Configured. Quit and reopen Claude after changes.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("Remove from Claude Desktop") { model.removeFromClaudeDesktop() }
            } else {
                if let other = model.claudeCommand {
                    Text("Claude points to a different copy: \(other)").font(.footnote)
                }
                Button("Add to Claude Desktop") { model.addToClaudeDesktop() }
            }
            Button("Copy configuration snippet") { model.copySnippet() }
            Text("For other MCP clients, use this command: \(model.executablePath) --stdio")
                .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private var diagnosticsSection: some View {
        Section("Diagnostics") {
            HStack {
                Button("Run self-test") { Task { await model.runSelfTest() } }
                    .disabled(model.authorization != .fullAccess)
                Button("Check EventKit features") { Task { await model.runFeatureProbe() } }
                    .disabled(model.authorization != .fullAccess)
                Button("Collect diagnostics") { Task { await model.collectDiagnostics() } }
                if model.busy { ProgressView().controlSize(.small) }
            }
            Text(
                "The self-test creates the temporary list MCP-Test, runs create, update, complete and delete "
                    + "in it, and removes it again. Your other lists are never touched."
            )
            .font(.footnote).foregroundStyle(.secondary)
            if !model.output.isEmpty {
                ScrollView {
                    Text(model.output)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(minHeight: 80, maxHeight: 260)
                Button("Copy output") { model.copyOutput() }
            }
        }
    }
}
#endif
