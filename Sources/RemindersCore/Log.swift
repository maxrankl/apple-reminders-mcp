import Foundation

/// Minimal logger. Everything goes to stderr: stdout is reserved for MCP protocol messages.
public enum Log {
    public static func info(_ message: @autoclosure () -> String) { write("info", message()) }
    public static func warning(_ message: @autoclosure () -> String) { write("warning", message()) }
    public static func error(_ message: @autoclosure () -> String) { write("error", message()) }

    private static func write(_ level: String, _ message: String) {
        let line = "[reminders-mcp] \(level): \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}
