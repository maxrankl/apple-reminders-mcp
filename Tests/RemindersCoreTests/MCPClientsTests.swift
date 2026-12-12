import Foundation
import Testing

@testable import RemindersCore

@Suite("MCP client setup")
struct MCPClientsTests {
    let exe = "/Applications/Reminders MCP.app/Contents/MacOS/reminders-mcp"

    @Test(arguments: MCPClient.allCases.filter { $0.format != nil })
    func installsAndRemovesFromEmptyFile(client: MCPClient) throws {
        let installed = try MCPClientConfig.installing(client, into: nil, executable: exe)
        #expect(MCPClientConfig.installedCommand(client, in: installed) == exe)
        let removed = try MCPClientConfig.removing(client, from: installed)
        #expect(MCPClientConfig.installedCommand(client, in: removed) == nil)
    }

    @Test(arguments: MCPClient.allCases)
    func everyClientHasSetupText(client: MCPClient) {
        #expect(!client.snippet(executable: exe).isEmpty)
        #expect(!client.summary.isEmpty)
        #expect(client.documentationURL?.hasPrefix("https://") == true)
        if client.format == nil && client != .other {
            #expect(client.terminalCommand(executable: exe) != nil)
        }
    }

    @Test func vsCodeUsesServersKeyAndType() throws {
        let data = try MCPClientConfig.installing(.vsCode, into: Data(#"{"inputs":[],"servers":{"x":{"type":"stdio","command":"/x"}}}"#.utf8), executable: exe)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["inputs"] != nil)
        let servers = try #require(root["servers"] as? [String: Any])
        #expect(servers["x"] != nil)
        let ours = try #require(servers["apple-reminders"] as? [String: Any])
        #expect(ours["type"] as? String == "stdio")
        #expect(ours["args"] as? [String] == ["--stdio"])
    }

    @Test func mcphostUsesCommandArray() throws {
        let data = try MCPClientConfig.installing(.ollamaMCPHost, into: nil, executable: exe)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let ours = try #require((root["mcpServers"] as? [String: Any])?["apple-reminders"] as? [String: Any])
        #expect(ours["type"] as? String == "local")
        #expect(ours["command"] as? [String] == [exe, "--stdio"])
    }

    @Test func refusesJSONWithComments() {
        #expect(throws: MCPClientConfig.ConfigError.self) {
            try MCPClientConfig.installing(.vsCode, into: Data("// mine\n{\"servers\":{}}".utf8), executable: exe)
        }
    }

    @Test func refusesNonObjectContainer() {
        #expect(throws: MCPClientConfig.ConfigError.self) {
            try MCPClientConfig.installing(.cursor, into: Data(#"{"mcpServers":[1]}"#.utf8), executable: exe)
        }
    }

    @Test func shellQuoting() {
        #expect(MCPClient.shellQuoted("/A B/it's") == #"'/A B/it'\''s'"#)
        #expect(
            MCPClient.claudeCode.terminalCommand(executable: exe)
                == "claude mcp add --scope user apple-reminders -- '\(exe)' --stdio")
    }

    // MARK: TOML

    @Test func tomlAppendsToExistingFile() {
        let existing = "model = \"o3\"\n\n[mcp_servers.other]\ncommand = \"npx\"\n"
        let out = TOMLServerConfig.installing(into: existing, name: "apple-reminders", command: exe, args: ["--stdio"])
        #expect(out.hasPrefix(existing))
        #expect(out.contains("[mcp_servers.apple-reminders]\ncommand = \"\(exe)\"\nargs = [\"--stdio\"]\n"))
        #expect(TOMLServerConfig.installedCommand(in: out, name: "apple-reminders") == exe)
        #expect(TOMLServerConfig.installedCommand(in: out, name: "other") == "npx")
    }

    @Test func tomlUpdatesInPlaceAndKeepsUserKeys() {
        let existing = """
            [mcp_servers.apple-reminders]
            command = "/old/path"
            args = [
              "--stdio",
            ]
            startup_timeout_sec = 60

            [mcp_servers.apple-reminders.env]
            REMINDERS_MCP_READONLY = "1"

            # next server
            [mcp_servers.other]
            command = "x"

            """
        let out = TOMLServerConfig.installing(into: existing, name: "apple-reminders", command: exe, args: ["--stdio"])
        #expect(TOMLServerConfig.installedCommand(in: out, name: "apple-reminders") == exe)
        #expect(!out.contains("/old/path"))
        #expect(out.contains("startup_timeout_sec = 60"))
        #expect(out.contains("REMINDERS_MCP_READONLY = \"1\""))
        #expect(out.components(separatedBy: "args = ").count == 2, "multi-line args replaced, not duplicated")
        #expect(!out.contains("  \"--stdio\","))

        let removed = TOMLServerConfig.removing(from: out, name: "apple-reminders")
        #expect(!removed.contains("apple-reminders"))
        #expect(!removed.contains("REMINDERS_MCP_READONLY"))
        #expect(removed.contains("# next server\n[mcp_servers.other]\ncommand = \"x\""))
    }

    @Test func tomlQuotedHeaderAndEscaping() {
        let existing = "[mcp_servers.\"apple-reminders\"]\ncommand = 'C:\\raw'\n"
        #expect(TOMLServerConfig.installedCommand(in: existing, name: "apple-reminders") == "C:\\raw")
        let tricky = "/Apps/Quote\"Back\\slash/reminders-mcp"
        let out = TOMLServerConfig.installing(into: existing, name: "apple-reminders", command: tricky, args: ["--stdio"])
        #expect(TOMLServerConfig.installedCommand(in: out, name: "apple-reminders") == tricky)
    }
}
