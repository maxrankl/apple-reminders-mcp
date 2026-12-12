import Foundation

/// Reads and edits Claude Desktop's `claude_desktop_config.json`. A thin wrapper around
/// `MCPClientConfig` for the most common client; other content of the file is preserved.
public enum ClaudeDesktopConfig {
    public typealias ConfigError = MCPClientConfig.ConfigError

    public static func fileURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        MCPClient.claudeDesktop.configURL(home: home)!
    }

    /// The server entry written by the app. No `env` block is needed: list selection,
    /// read-only and delete are configured in the app. Environment variables can still be
    /// added by hand and then further restrict access.
    public static func entry(command: String) -> [String: Any] {
        MCPClient.claudeDesktop.entry(executable: command)
    }

    public static func installing(into existing: Data?, command: String) throws -> Data {
        try MCPClientConfig.installing(.claudeDesktop, into: existing, executable: command)
    }

    public static func removing(from existing: Data?) throws -> Data {
        try MCPClientConfig.removing(.claudeDesktop, from: existing)
    }

    /// The command currently configured for this server, if any.
    public static func installedCommand(in data: Data?) -> String? {
        MCPClientConfig.installedCommand(.claudeDesktop, in: data)
    }

    /// A snippet to paste manually (also shown in the app and README).
    public static func snippet(command: String) -> String {
        MCPClient.claudeDesktop.snippet(executable: command)
    }
}
