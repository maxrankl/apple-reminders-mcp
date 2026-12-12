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
                            + "connecting an MCP client. The client configuration points to the app's location.",
                        systemImage: "exclamationmark.triangle")
                }
            }
            accessSection
            listsSection
            permissionsSection
            connectionSection
            clientsSection
            diagnosticsSection
            Section {
                Text(
                    "Reminders MCP opens no ports and makes no network connections, except one request to "
                        + "GitHub when you click Check for updates. MCP clients talk to it "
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

    private static let accountWidth: CGFloat = 110
    private static let accessWidth: CGFloat = 140

    private var listsSection: some View {
        Section("Lists MCP clients may access") {
            Toggle("Hide lists I haven't allowed, including new ones", isOn: $model.settings.restrictLists)
            if model.authorization != .fullAccess {
                Text("Grant access to see your lists.").foregroundStyle(.secondary)
            } else if model.lists.isEmpty {
                Text("No reminder lists found.").foregroundStyle(.secondary)
            } else {
                HStack {
                    Button {
                        model.toggleAllChecked()
                    } label: {
                        Label(
                            "Select all",
                            systemImage: model.allCheckedState.all
                                ? "checkmark.square.fill"
                                : model.allCheckedState.some ? "minus.square.fill" : "square")
                    }
                    .buttonStyle(.borderless)
                    .help("Check or uncheck every list.")
                    Spacer()
                }
                // Plain rows instead of a Table: a Table inside the scrolling Form gets a fixed
                // height and clips its rows. Rows grow with the number of lists and scroll with
                // the window.
                HStack(spacing: 10) {
                    Color.clear.frame(width: 18, height: 1)
                    Text("List").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Account").frame(width: Self.accountWidth, alignment: .leading)
                    Text("Access").frame(width: Self.accessWidth, alignment: .leading)
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(model.sortedLists) { list in
                    HStack(spacing: 10) {
                        Toggle(
                            "Select \(list.title)",
                            isOn: Binding(get: { model.isChecked(list) }, set: { model.setChecked(list, $0) })
                        )
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .frame(width: 18)
                        HStack(spacing: 6) {
                            Text(list.title).lineLimit(1).truncationMode(.tail)
                            if !list.allowsModifications {
                                Text("read-only in Reminders").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { model.setChecked(list, !model.isChecked(list)) }
                        Text(list.sourceTitle.isEmpty ? "–" : list.sourceTitle)
                            .foregroundStyle(.secondary).lineLimit(1)
                            .frame(width: Self.accountWidth, alignment: .leading)
                        Picker(
                            "Access",
                            selection: Binding(
                                get: { model.access(list) },
                                set: { model.setAccess($0, for: [list.id]) })
                        ) {
                            ForEach(ListAccess.allCases, id: \.self) { access in
                                Text(access.label).tag(access)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: Self.accessWidth)
                        .help(
                            list.allowsModifications
                                ? "Hidden: invisible to MCP clients. Read: visible, not changeable. Read & write: full access."
                                : "Reminders doesn't allow changes to this list, so MCP clients can read it at most.")
                    }
                }

                HStack {
                    Text(
                        model.selectedListIDs.isEmpty
                            ? "Check the lists to change, then set them to:"
                            : "Set \(model.selectedListIDs.count) checked list(s) to:"
                    )
                    .font(.callout).foregroundStyle(.secondary)
                    ForEach(ListAccess.allCases, id: \.self) { access in
                        Button(access.label) { model.setAccessForSelection(access) }
                            .disabled(model.selectedListIDs.isEmpty)
                    }
                    Spacer()
                }

                if model.settings.readOnly {
                    Text("Read-only is on for all lists (below), so Read & write currently acts as Read.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if model.settings.restrictLists && model.settings.allowedListIDs.isEmpty {
                    Text("Every list is hidden, so MCP clients cannot see any reminders.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if model.staleSelections > 0 {
                    Text("\(model.staleSelections) allowed list(s) no longer exist and are ignored.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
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

    private var clientsSection: some View {
        Section("Connect an MCP client") {
            Picker("Client", selection: $model.selectedClient) {
                ForEach(MCPClient.allCases) { client in
                    Text(client.displayName).tag(client)
                }
            }
            let client = model.selectedClient
            Text(client.summary).font(.footnote).foregroundStyle(.secondary)
            clientStatus(client)
            HStack {
                switch model.state(of: client) {
                case .configured:
                    Button("Remove from \(client.displayName)") { model.removeServer(from: client) }
                case .notConfigured, .otherCopy:
                    Button("Add to \(client.displayName)") { model.addServer(to: client) }
                case .notInstalled, .manual:
                    EmptyView()
                }
                if model.terminalCommand(for: client) != nil {
                    Button("Copy Terminal command") { model.copyTerminalCommand(for: client) }
                }
                Button("Copy configuration") { model.copySnippet(for: client) }
                if client.configURL(home: SettingsModel.home) != nil {
                    Button("Show file") { model.revealConfig(of: client) }
                        .disabled(model.state(of: client) == .notInstalled)
                }
                Button("Setup guide") { model.openDocumentation(for: client) }
            }
            if let command = model.terminalCommand(for: client) {
                Text(command)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            } else {
                Text(model.snippet(for: client))
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            }
            if !model.configuredClients.isEmpty {
                Text("Connected: " + model.configuredClients.map(\.displayName).joined(separator: ", "))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func clientStatus(_ client: MCPClient) -> some View {
        switch model.state(of: client) {
        case .configured:
            Label("Configured for this copy of the app.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .otherCopy(let other):
            Label("Points to a different copy: \(other)", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case .notConfigured:
            Label("Not configured yet.", systemImage: "circle")
                .foregroundStyle(.secondary)
        case .notInstalled:
            Label(
                "\(client.displayName) does not seem to be installed (no configuration folder). "
                    + "Install and open it once, or copy the configuration.",
                systemImage: "questionmark.circle"
            )
            .foregroundStyle(.secondary)
        case .manual:
            EmptyView()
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
            HStack {
                Button("Check for updates") { Task { await model.checkForUpdates() } }
                if model.updatePage != nil {
                    Button("Open release page") { model.openUpdatePage() }
                }
                if let status = model.updateStatus {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text(
                "Checking for updates is the only time Reminders MCP goes online: one request to GitHub, "
                    + "only when you click. Nothing is downloaded or installed automatically."
            )
            .font(.footnote).foregroundStyle(.secondary)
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
