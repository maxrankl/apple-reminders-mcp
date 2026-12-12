#if os(macOS)
import Foundation
import RemindersCore

/// XPC interface between the stdio bridge (started by the MCP client) and the background
/// agent (started on demand by launchd). Arguments and results are JSON bytes, so the
/// interface stays trivial. This is local inter-process communication through launchd;
/// no sockets or ports are opened.
@objc public protocol RemindersAgentXPC {
    func callTool(
        _ name: String, arguments: Data, environment: Data,
        reply: @escaping (_ result: Data, _ isError: Bool) -> Void)
    func ping(reply: @escaping (_ version: String) -> Void)
}

enum XPCSecurity {
    /// Both sides only talk to processes signed with the app's identifier.
    static let requirement = "identifier \"\(AppIdentity.bundleIdentifier)\""
}

// MARK: - Agent side

/// Hosts the XPC Mach service. Runs inside the app bundle under launchd, so macOS
/// attributes Reminders access to "Reminders MCP" itself, not to the MCP client.
public final class AgentListener: NSObject, NSXPCListenerDelegate {
    private let backend: any ToolBackend
    private let listener = NSXPCListener(machServiceName: AppIdentity.machServiceName)
    private let activity = ActivityTracker()
    /// The agent exits after this many idle seconds; launchd restarts it on the next call.
    private let idleTimeout: TimeInterval

    public init(backend: any ToolBackend, idleTimeout: TimeInterval = 120) {
        self.backend = backend
        self.idleTimeout = idleTimeout
    }

    public func run() -> Never {
        listener.delegate = self
        listener.resume()
        Log.info("Agent listening on \(AppIdentity.machServiceName)")
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [activity, idleTimeout] in
            if activity.isIdle(for: idleTimeout) {
                Log.info("Agent idle; exiting (launchd starts it again on demand).")
                exit(0)
            }
        }
        timer.resume()
        dispatchMain()
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(XPCSecurity.requirement)
        connection.exportedInterface = NSXPCInterface(with: RemindersAgentXPC.self)
        connection.exportedObject = AgentService(backend: backend, activity: activity)
        activity.connectionOpened()
        connection.invalidationHandler = { [activity] in activity.connectionClosed() }
        connection.resume()
        return true
    }
}

final class AgentService: NSObject, RemindersAgentXPC {
    private let backend: any ToolBackend
    private let activity: ActivityTracker

    init(backend: any ToolBackend, activity: ActivityTracker) {
        self.backend = backend
        self.activity = activity
    }

    func callTool(
        _ name: String, arguments: Data, environment: Data, reply: @escaping (Data, Bool) -> Void
    ) {
        activity.touch()
        let backend = self.backend
        let activity = self.activity
        Task {
            let args = (try? JSONValue.decodeObject(from: arguments)) ?? [:]
            let env = (try? JSONDecoder().decode(EnvironmentConfig.self, from: environment)) ?? EnvironmentConfig()
            let result = await backend.call(name: name, arguments: args, environment: env)
            activity.touch()
            reply(result.json, result.isError)
        }
    }

    func ping(reply: @escaping (String) -> Void) {
        activity.touch()
        reply(AppIdentity.version)
    }
}

final class ActivityTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var connections = 0
    private var lastActivity = Date()

    func touch() { lock.lock(); lastActivity = Date(); lock.unlock() }
    func connectionOpened() { lock.lock(); connections += 1; lastActivity = Date(); lock.unlock() }
    func connectionClosed() { lock.lock(); connections = max(0, connections - 1); lastActivity = Date(); lock.unlock() }
    func isIdle(for seconds: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return connections == 0 && Date().timeIntervalSince(lastActivity) > seconds
    }
}

// MARK: - Bridge side

/// Forwards tool calls to the background agent.
public final class AgentClient: ToolBackend, @unchecked Sendable {
    private let connection: NSXPCConnection

    public static let unavailableHint =
        "The Reminders MCP background service could not be reached. Open the Reminders MCP app and "
        + "turn on 'Allow MCP clients to connect'. If macOS asks, allow it in System Settings > "
        + "General > Login Items & Extensions. Then try again."

    public init() {
        connection = NSXPCConnection(machServiceName: AppIdentity.machServiceName, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: RemindersAgentXPC.self)
        connection.setCodeSigningRequirement(XPCSecurity.requirement)
        connection.resume()
    }

    deinit { connection.invalidate() }

    public func call(name: String, arguments: [String: JSONValue], environment: EnvironmentConfig) async
        -> ToolResult
    {
        let encoder = JSONEncoder()
        let argumentData = (try? encoder.encode(arguments)) ?? Data("{}".utf8)
        let environmentData = (try? encoder.encode(environment)) ?? Data("{}".utf8)

        return await withCheckedContinuation { continuation in
            let once = Once()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                Log.error("XPC error: \(error.localizedDescription)")
                once.run {
                    continuation.resume(
                        returning: .failure(ToolError(.storeError, Self.unavailableHint)))
                }
            }
            guard let agent = proxy as? RemindersAgentXPC else {
                once.run { continuation.resume(returning: .failure(ToolError(.storeError, Self.unavailableHint))) }
                return
            }
            agent.callTool(name, arguments: argumentData, environment: environmentData) { data, isError in
                once.run { continuation.resume(returning: ToolResult(isError: isError, json: data)) }
            }
        }
    }

    /// Returns the agent's version, or nil if it cannot be reached within the timeout.
    public func ping(timeout: TimeInterval = 3) async -> String? {
        await withCheckedContinuation { continuation in
            let once = Once()
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                once.run { continuation.resume(returning: nil) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.run { continuation.resume(returning: nil) }
            }
            (proxy as? RemindersAgentXPC)?.ping { version in
                once.run { continuation.resume(returning: version) }
            }
        }
    }
}

/// Runs a closure at most once (XPC may call either the reply or the error handler).
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        lock.unlock()
        body()
    }
}
#endif
