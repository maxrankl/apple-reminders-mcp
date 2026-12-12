import Foundation

/// Identifiers shared by the app, the background agent and the stdio bridge.
public enum AppIdentity {
    public static let version = "0.1.0"
    public static let bundleIdentifier = "io.github.maxrankl.reminders-mcp"
    /// XPC Mach service of the on-demand background agent (local IPC, no network).
    public static let machServiceName = "io.github.maxrankl.reminders-mcp.agent"
    /// Name of the launchd plist inside `Contents/Library/LaunchAgents`.
    public static let launchAgentPlistName = "io.github.maxrankl.reminders-mcp.agent.plist"
    /// Key used in claude_desktop_config.json.
    public static let claudeServerKey = "apple-reminders"
}
