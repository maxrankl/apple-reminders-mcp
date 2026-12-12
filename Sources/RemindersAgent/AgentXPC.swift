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
    /// Both sides only talk to processes with the same code-signing identity as themselves:
    /// the same signing identifier and, for Developer ID builds, the same Team ID.
    /// Returns nil (no requirement) only if the own signature cannot be read.
    static let requirement: String? = {
        guard let path = Bundle.main.executableURL?.path,
            let info = SigningInfo.read(path: path), let identifier = info.identifier
        else {
            Log.warning("Could not read this executable's code signature; XPC peers are not checked.")
            return nil
        }
        if let team = info.teamID, !team.isEmpty {
            return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        }
        return "identifier \"\(identifier)\""
    }()

    static func apply(to connection: NSXPCConnection) {
        if let requirement { connection.setCodeSigningRequirement(requirement) }
    }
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
        Log.info(
            "Agent \(AppIdentity.version) listening on \(AppIdentity.machServiceName) "
                + "(executable: \(Bundle.main.executableURL?.path ?? "?"), "
                + "peer requirement: \(XPCSecurity.requirement ?? "none"))")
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
        XPCSecurity.apply(to: connection)
        Log.info("Agent accepted a connection from pid \(connection.processIdentifier).")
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
            if result.isError { Log.info("\(name) returned an error: \(result.text)") }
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
        "The Reminders MCP background service could not be reached. Open the Reminders MCP app, "
        + "turn on 'Allow MCP clients to connect' and, if macOS asks, allow it in System Settings > "
        + "General > Login Items & Extensions. If it is already on, click 'Re-register background "
        + "service' in the app, then 'Collect diagnostics'."

    /// Seconds to wait for the agent before giving up on a call.
    let timeout: TimeInterval

    public init(timeout: TimeInterval = 60) {
        self.timeout = timeout
        connection = NSXPCConnection(machServiceName: AppIdentity.machServiceName, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: RemindersAgentXPC.self)
        XPCSecurity.apply(to: connection)
        connection.interruptionHandler = { Log.warning("XPC connection to the agent was interrupted (agent exited or crashed).") }
        connection.invalidationHandler = { Log.warning("XPC connection to the agent was invalidated.") }
        connection.resume()
    }

    /// Builds the error returned to the MCP client, with the underlying cause and the
    /// background service's registration state, so the problem is visible in Claude too.
    static func unavailable(_ error: Error?) -> ToolError {
        var details: [String] = []
        if let error {
            let ns = error as NSError
            details.append("cause: \(ns.domain) \(ns.code) (\(ns.localizedDescription))")
        }
        details.append("background service: \(ServiceStatus.current().description)")
        let message = unavailableHint + " [" + details.joined(separator: "; ") + "]"
        Log.error(message)
        return ToolError(.storeError, message)
    }

    deinit { connection.invalidate() }

    public func call(name: String, arguments: [String: JSONValue], environment: EnvironmentConfig) async
        -> ToolResult
    {
        let encoder = JSONEncoder()
        let argumentData = (try? encoder.encode(arguments)) ?? Data("{}".utf8)
        let environmentData = (try? encoder.encode(environment)) ?? Data("{}".utf8)

        let timeout = self.timeout
        return await withCheckedContinuation { continuation in
            let once = Once()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                once.run { continuation.resume(returning: .failure(Self.unavailable(error))) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.run {
                    let error = NSError(
                        domain: "RemindersMCP", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "no answer within \(Int(timeout)) s"])
                    continuation.resume(returning: .failure(Self.unavailable(error)))
                }
            }
            guard let agent = proxy as? RemindersAgentXPC else {
                once.run { continuation.resume(returning: .failure(Self.unavailable(nil))) }
                return
            }
            agent.callTool(name, arguments: argumentData, environment: environmentData) { data, isError in
                once.run { continuation.resume(returning: ToolResult(isError: isError, json: data)) }
            }
        }
    }

    /// Asks the agent for its version. Returns the version, or the error that occurred.
    public func ping(timeout: TimeInterval = 5) async -> Result<String, NSError> {
        await withCheckedContinuation { continuation in
            let once = Once()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                once.run { continuation.resume(returning: .failure(error as NSError)) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.run {
                    continuation.resume(
                        returning: .failure(
                            NSError(
                                domain: "RemindersMCP", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "no answer within \(Int(timeout)) s"])))
                }
            }
            guard let agent = proxy as? RemindersAgentXPC else {
                once.run {
                    continuation.resume(
                        returning: .failure(
                            NSError(domain: "RemindersMCP", code: 2, userInfo: [NSLocalizedDescriptionKey: "no proxy"])))
                }
                return
            }
            agent.ping { version in
                once.run { continuation.resume(returning: .success(version)) }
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
