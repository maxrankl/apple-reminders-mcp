import Foundation

/// Minimal logger. Everything goes to stderr (stdout is reserved for MCP protocol messages)
/// and, once `enableFileLog` was called, also to a local log file so that problems in the
/// background agent (whose stderr launchd discards) can be shown in the app.
public enum Log {
    public static func info(_ message: @autoclosure () -> String) { write("info", message()) }
    public static func warning(_ message: @autoclosure () -> String) { write("warning", message()) }
    public static func error(_ message: @autoclosure () -> String) { write("error", message()) }

    /// `~/Library/Logs/Reminders MCP/reminders-mcp.log`
    public static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Reminders MCP/reminders-mcp.log")
    }

    private static let state = LogState()

    /// Starts appending to `fileURL`. `role` (e.g. "agent", "stdio") prefixes every line.
    public static func enableFileLog(role: String) {
        state.enable(role: role, url: fileURL)
    }

    /// The last `lines` lines of the log file (for the app's diagnostics).
    public static func tail(lines: Int = 40) -> String {
        guard let data = try? Data(contentsOf: fileURL) else { return "(no log file yet)" }
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }

    private static func write(_ level: String, _ message: String) {
        let line = "[reminders-mcp] \(level): \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
        state.append(level: level, message: message)
    }
}

private final class LogState: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: FileHandle?
    private var role = ""
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f
    }()

    func enable(role: String, url: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard handle == nil else { return }
        self.role = role
        let fm = FileManager.default
        // The log can contain list names and error details: readable by this user only.
        try? fm.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        // Keep the file small: start over once it exceeds 1 MB.
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000 {
            try? fm.removeItem(at: url)
        }
        if !fm.fileExists(atPath: url.path) {
            _ = fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    func append(level: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return }
        let line = "\(formatter.string(from: Date())) [\(role) pid \(ProcessInfo.processInfo.processIdentifier)] \(level): \(message)\n"
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
