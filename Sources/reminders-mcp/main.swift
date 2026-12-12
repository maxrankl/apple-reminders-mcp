import Foundation
import RemindersCore
import RemindersMCP

#if os(macOS)
import RemindersAgent
import RemindersApp
import RemindersEventKit
#endif

// One executable, several roles:
//
//   (no arguments)     Opens the settings window (when started as Reminders MCP.app).
//   --stdio            MCP server on stdin/stdout. This is what MCP clients start.
//                      Forwards tool calls to the background agent over local XPC.
//                      With REMINDERS_MCP_DIRECT=1 it accesses Reminders in-process instead.
//   --agent            Background agent; started on demand by launchd, never by hand.
//   --authorize        Requests Reminders access and prints the resulting status.
//   --self-test        Runs create → update → complete → delete in the throwaway list MCP-Test.
//   --feature-probe    Reports which reminder features EventKit exposes.
//   --demo             MCP server with built-in sample data; never touches Reminders.
//   --client-config    Prints the configuration for an MCP client (see MCPClients.swift).

let usage = """
    reminders-mcp \(AppIdentity.version): local MCP server for Apple Reminders.

    Usage:
      reminders-mcp                 open the settings window (from the .app bundle)
      reminders-mcp --stdio         run the MCP server on stdin/stdout (for MCP clients)
      reminders-mcp --authorize     request Reminders access and print the status
      reminders-mcp --self-test     run the integration test in the list MCP-Test
      reminders-mcp --feature-probe report which features EventKit exposes
      reminders-mcp --demo          run the MCP server with sample data only
      reminders-mcp --client-config [client]
                                    print the setup for an MCP client (no client: list them)
      reminders-mcp --version | --help

    Environment (optional, can only restrict further what the app allows):
      REMINDERS_MCP_LISTS=Work,Errands…   only these list titles
      REMINDERS_MCP_READONLY=1             disable all write tools
      REMINDERS_MCP_ALLOW_DELETE=0         force delete_reminder off
      REMINDERS_MCP_DIRECT=1               --stdio without the background agent (the process
                                           that launches the server then needs Reminders access)

    """

func runAsync(_ body: @escaping @Sendable () async -> Int32) -> Never {
    Task {
        let code = await body()
        exit(code)
    }
    dispatchMain()
}

let arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
let mode = arguments.first ?? ""
let environment = EnvironmentConfig.from()
for warning in environment.warnings { Log.warning(warning) }

switch mode {
case "--help", "-h":
    print(usage, terminator: "")
    exit(0)

case "--version":
    print(AppIdentity.version)
    exit(0)

case "--client-config":
    // The executable path MCP clients should start: this binary, resolved to an absolute path.
    let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0]
    guard arguments.count > 1, let client = MCPClient(rawValue: arguments[1]) else {
        print("Usage: reminders-mcp --client-config <client>\n\nClients:")
        for client in MCPClient.allCases {
            print("  \(client.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0)) \(client.displayName)")
        }
        exit(arguments.count > 1 ? 2 : 0)
    }
    print("\(client.displayName)\n\(client.summary)\n")
    if let path = client.relativeConfigPath { print("Config file: ~/\(path)\n") }
    if let command = client.terminalCommand(executable: executable) { print("Terminal command:\n\(command)\n") }
    print("Configuration:\n\(client.snippet(executable: executable))")
    if let docs = client.documentationURL { print("\nSetup guide: \(docs)") }
    exit(0)

case "--demo":
    runAsync {
        Log.info("Demo mode: serving sample data, Reminders is not accessed.")
        let service = ToolService(store: await InMemoryReminderStore.demo())
        let backend = LocalToolBackend(service: service, appSettings: { nil })
        do {
            try await MCPStdioServer.run(backend: backend, environment: environment, version: AppIdentity.version)
            return 0
        } catch {
            Log.error("MCP server stopped: \(error)")
            return 1
        }
    }

#if os(macOS)
case "--stdio":
    let direct = ProcessInfo.processInfo.environment["REMINDERS_MCP_DIRECT"] == "1"
    Log.enableFileLog(role: "stdio")
    Log.info("MCP bridge \(AppIdentity.version) started (parent pid \(getppid()), direct=\(direct)).")
    runAsync {
        let backend: any ToolBackend
        if direct {
            Log.info("Direct mode: accessing Reminders in this process.")
            let isBundled = Bundle.main.bundlePath.hasSuffix(".app")
            backend = LocalToolBackend(
                service: ToolService(store: EventKitReminderStore()),
                appSettings: { isBundled ? AppSettings.load(from: .standard) : nil })
        } else {
            backend = AgentClient()
        }
        do {
            try await MCPStdioServer.run(backend: backend, environment: environment, version: AppIdentity.version)
            return 0
        } catch {
            Log.error("MCP server stopped: \(error)")
            return 1
        }
    }

case "--agent":
    Log.enableFileLog(role: "agent")
    let service = ToolService(store: EventKitReminderStore())
    // App settings are re-read on every call, so changes in the window apply immediately.
    let backend = LocalToolBackend(service: service, appSettings: { AppSettings.load(from: .standard) })
    AgentListener(backend: backend).run()

case "--authorize":
    runAsync {
        let store = EventKitReminderStore()
        var status = await store.authorizationStatus()
        if status == .notDetermined {
            status = await store.requestAccess()
        }
        print("Reminders authorization status: \(status.rawValue)")
        if status != .fullAccess {
            print(ToolError.permissionHint)
            return 1
        }
        return 0
    }

case "--self-test":
    runAsync {
        let store = EventKitReminderStore()
        if await store.authorizationStatus() == .notDetermined { _ = await store.requestAccess() }
        guard await store.authorizationStatus() == .fullAccess else {
            print(ToolError.permissionHint)
            return 1
        }
        var created = false
        var testListID = ""
        do {
            let result = try await store.ensureTestList()
            created = result.created
            testListID = result.list.id
        } catch {
            print("Could not create the list \(SelfTest.listName): \(error)")
            return 1
        }
        let ok = await SelfTest.run(service: ToolService(store: store)) { print($0) }
        if created {
            _ = try? await store.removeTestList(id: testListID)
            print("Removed the temporary list \(SelfTest.listName).")
        }
        return ok ? 0 : 1
    }

case "--feature-probe":
    runAsync {
        let store = EventKitReminderStore()
        if await store.authorizationStatus() == .notDetermined { _ = await store.requestAccess() }
        for line in await store.featureProbe() { print(line) }
        return 0
    }

case "":
    Log.enableFileLog(role: "app")
    SettingsAppLauncher.run()
#endif

default:
    #if os(macOS)
    FileHandle.standardError.write(Data("Unknown option '\(mode)'.\n\n\(usage)".utf8))
    #else
    FileHandle.standardError.write(
        Data("Reminders access needs macOS. On this platform only --demo, --help and --version work.\n\n\(usage)".utf8))
    #endif
    exit(2)
}
