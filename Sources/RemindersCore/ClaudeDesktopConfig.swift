import Foundation

/// Reads and edits Claude Desktop's `claude_desktop_config.json` so that the app can add or
/// remove this server without the user opening a terminal or editor. Other content of the
/// file is preserved.
public enum ClaudeDesktopConfig {
    public static func fileURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }

    public struct ConfigError: Error, CustomStringConvertible {
        public let description: String
    }

    static func parse(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ConfigError(description: "claude_desktop_config.json is not valid JSON; it was left unchanged.")
        }
        guard let dictionary = object as? [String: Any] else {
            throw ConfigError(description: "claude_desktop_config.json does not contain a JSON object; it was left unchanged.")
        }
        return dictionary
    }

    static func serialize(_ object: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(Data("\n".utf8))
        return data
    }

    /// The server entry written by the app. No `env` block is needed: list selection,
    /// read-only and delete are configured in the app. Environment variables can still be
    /// added by hand and then further restrict access.
    public static func entry(command: String) -> [String: Any] {
        ["command": command, "args": ["--stdio"]]
    }

    public static func installing(into existing: Data?, command: String) throws -> Data {
        var root = try parse(existing)
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        var entry = servers[AppIdentity.claudeServerKey] as? [String: Any] ?? [:]
        for (key, value) in Self.entry(command: command) { entry[key] = value }
        servers[AppIdentity.claudeServerKey] = entry
        root["mcpServers"] = servers
        return try serialize(root)
    }

    public static func removing(from existing: Data?) throws -> Data {
        var root = try parse(existing)
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers[AppIdentity.claudeServerKey] = nil
        root["mcpServers"] = servers
        return try serialize(root)
    }

    /// The command currently configured for this server, if any.
    public static func installedCommand(in data: Data?) -> String? {
        guard let root = try? parse(data),
            let servers = root["mcpServers"] as? [String: Any],
            let entry = servers[AppIdentity.claudeServerKey] as? [String: Any]
        else { return nil }
        return entry["command"] as? String
    }

    /// A snippet to paste manually (also shown in the app and README).
    public static func snippet(command: String) -> String {
        let root: [String: Any] = ["mcpServers": [AppIdentity.claudeServerKey: entry(command: command)]]
        return (try? serialize(root)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
