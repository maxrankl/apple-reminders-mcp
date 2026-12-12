import Foundation
import Testing

@testable import RemindersCore

@Suite("Claude Desktop config editing")
struct ClaudeDesktopConfigTests {
    let command = "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp"

    @Test func createsConfigFromNothing() throws {
        let data = try ClaudeDesktopConfig.installing(into: nil, command: command)
        #expect(ClaudeDesktopConfig.installedCommand(in: data) == command)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"--stdio\""))
        #expect(text.contains("/Applications/Reminders MCP.app"), "slashes are not escaped")
    }

    @Test func preservesOtherServersAndSettings() throws {
        let existing = Data(#"{"globalShortcut":"Cmd+Space","mcpServers":{"other":{"command":"/bin/other","args":["x"]},"apple-reminders":{"command":"/old","env":{"REMINDERS_MCP_READONLY":"1"}}}}"#.utf8)
        let data = try ClaudeDesktopConfig.installing(into: existing, command: command)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["globalShortcut"] as? String == "Cmd+Space")
        let servers = try #require(root["mcpServers"] as? [String: Any])
        #expect((servers["other"] as? [String: Any])?["command"] as? String == "/bin/other")
        let ours = try #require(servers["apple-reminders"] as? [String: Any])
        #expect(ours["command"] as? String == command)
        #expect((ours["env"] as? [String: String])?["REMINDERS_MCP_READONLY"] == "1", "hand-added env is kept")
    }

    @Test func removesOnlyOurEntry() throws {
        let existing = try ClaudeDesktopConfig.installing(into: Data(#"{"mcpServers":{"other":{"command":"/x"}}}"#.utf8), command: command)
        let data = try ClaudeDesktopConfig.removing(from: existing)
        #expect(ClaudeDesktopConfig.installedCommand(in: data) == nil)
        #expect(String(decoding: data, as: UTF8.self).contains("\"other\""))
    }

    @Test func refusesToOverwriteInvalidJSON() {
        #expect(throws: ClaudeDesktopConfig.ConfigError.self) {
            try ClaudeDesktopConfig.installing(into: Data("{ not json".utf8), command: command)
        }
        #expect(throws: ClaudeDesktopConfig.ConfigError.self) {
            try ClaudeDesktopConfig.installing(into: Data("[1,2]".utf8), command: command)
        }
    }

    @Test func snippetIsValidJSON() throws {
        let snippet = ClaudeDesktopConfig.snippet(command: command)
        #expect(ClaudeDesktopConfig.installedCommand(in: Data(snippet.utf8)) == command)
    }
}
