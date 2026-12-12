import Foundation

/// The MCP clients the settings app can connect, and how each one is configured.
///
/// Config locations and formats were checked against each client's documentation on
/// 2026-12-12 (see docs/CLIENTS.md). Every client gets the same server: this app's
/// executable with the single argument `--stdio`.
public enum MCPClient: String, CaseIterable, Sendable, Identifiable {
    case claudeDesktop = "claude-desktop"
    case claudeCode = "claude-code"
    case chatGPT = "chatgpt-codex"
    case cursor = "cursor"
    case grokBuild = "grok-build"
    case vsCode = "vscode"
    case lmStudio = "lm-studio"
    case geminiCLI = "gemini-cli"
    case ollamaMCPHost = "ollama-mcphost"
    case other = "other"

    public var id: String { rawValue }

    /// How the client stores its MCP servers.
    public enum ConfigFormat: Sendable, Equatable {
        /// A JSON object whose `containerKey` maps server names to `{command, args}`.
        case json(containerKey: String, includeType: Bool)
        /// MCPHost: `{"mcpServers": {name: {"type": "local", "command": [exe, args…]}}}`.
        case mcphost
        /// TOML `[mcp_servers.<name>]` tables (Codex / ChatGPT desktop, Grok Build CLI).
        case toml
    }

    public var displayName: String {
        switch self {
        case .claudeDesktop: return "Claude Desktop"
        case .claudeCode: return "Claude Code"
        case .chatGPT: return "ChatGPT desktop / Codex"
        case .cursor: return "Cursor / Grok Build editor"
        case .grokBuild: return "Grok Build CLI"
        case .vsCode: return "VS Code (GitHub Copilot)"
        case .lmStudio: return "LM Studio"
        case .geminiCLI: return "Gemini CLI"
        case .ollamaMCPHost: return "Ollama (via MCPHost)"
        case .other: return "Other MCP client"
        }
    }

    /// One sentence shown under the picker.
    public var summary: String {
        switch self {
        case .claudeDesktop:
            return "Adds the server to claude_desktop_config.json. Quit Claude with ⌘Q and reopen it afterwards."
        case .claudeCode:
            return "Run the command below once in Terminal. It registers the server for all your projects (user scope)."
        case .chatGPT:
            return "ChatGPT desktop, the Codex CLI and the Codex IDE extension share ~/.codex/config.toml. Restart the app afterwards."
        case .cursor:
            return "Adds the server to ~/.cursor/mcp.json, which the editor and the Grok Build CLI both read. Reload MCP servers afterwards."
        case .grokBuild:
            return "Adds the server to ~/.grok/config.toml. Check it with `grok mcp list`."
        case .vsCode:
            return "Adds the server to your VS Code user mcp.json. Start it from the MCP view or Copilot Chat's tool picker."
        case .lmStudio:
            return "Adds the server to ~/.lmstudio/mcp.json. Use a model that supports tool use."
        case .geminiCLI:
            return "Adds the server to ~/.gemini/settings.json. Check it with /mcp inside Gemini CLI."
        case .ollamaMCPHost:
            return "Ollama has no built-in MCP client. MCPHost connects Ollama models to MCP servers; this writes ~/.mcphost.json."
        case .other:
            return "Any MCP client that can start a local stdio server works. Use the command and argument below."
        }
    }

    /// Path of the config file, relative to the home folder. `nil` when the app does not
    /// edit a file for this client.
    public var relativeConfigPath: String? {
        switch self {
        case .claudeDesktop: return "Library/Application Support/Claude/claude_desktop_config.json"
        case .claudeCode, .other: return nil
        case .chatGPT: return ".codex/config.toml"
        case .cursor: return ".cursor/mcp.json"
        case .grokBuild: return ".grok/config.toml"
        case .vsCode: return "Library/Application Support/Code/User/mcp.json"
        case .lmStudio: return ".lmstudio/mcp.json"
        case .geminiCLI: return ".gemini/settings.json"
        case .ollamaMCPHost: return ".mcphost.json"
        }
    }

    public var format: ConfigFormat? {
        switch self {
        case .claudeDesktop, .lmStudio, .geminiCLI: return .json(containerKey: "mcpServers", includeType: false)
        case .cursor: return .json(containerKey: "mcpServers", includeType: true)
        case .vsCode: return .json(containerKey: "servers", includeType: true)
        case .chatGPT, .grokBuild: return .toml
        case .ollamaMCPHost: return .mcphost
        case .claudeCode, .other: return nil
        }
    }

    /// Whether the app may create the config folder when it does not exist yet. For the
    /// other clients a missing folder means the client is not installed.
    public var createsMissingFolder: Bool {
        self == .claudeDesktop || self == .ollamaMCPHost
    }

    public func configURL(home: URL) -> URL? {
        relativeConfigPath.map { home.appendingPathComponent($0) }
    }

    /// Documentation for setting up MCP servers in this client.
    public var documentationURL: String? {
        switch self {
        case .claudeDesktop: return "https://modelcontextprotocol.io/docs/develop/connect-local-servers"
        case .claudeCode: return "https://code.claude.com/docs/en/mcp"
        case .chatGPT: return "https://developers.openai.com/codex/mcp"
        case .cursor: return "https://cursor.com/docs/mcp"
        case .grokBuild: return "https://docs.x.ai/build/features/mcp-servers"
        case .vsCode: return "https://code.visualstudio.com/docs/copilot/customization/mcp-servers"
        case .lmStudio: return "https://lmstudio.ai/docs/app/mcp"
        case .geminiCLI: return "https://github.com/google-gemini/gemini-cli/blob/main/docs/tools/mcp-server.md"
        case .ollamaMCPHost: return "https://github.com/mark3labs/mcphost"
        case .other: return "https://modelcontextprotocol.io/clients"
        }
    }

    // MARK: Snippets and commands

    /// A Terminal command that registers the server, for clients that have one.
    public func terminalCommand(executable: String) -> String? {
        let name = AppIdentity.claudeServerKey
        let exe = Self.shellQuoted(executable)
        switch self {
        case .claudeCode: return "claude mcp add --scope user \(name) -- \(exe) --stdio"
        case .chatGPT: return "codex mcp add \(name) -- \(exe) --stdio"
        case .grokBuild: return "grok mcp add \(name) -- \(exe) --stdio"
        case .vsCode:
            let json = MCPClientConfig.compactJSON([
                "name": name, "type": "stdio", "command": executable, "args": ["--stdio"],
            ])
            return "code --add-mcp \(Self.shellQuoted(json))"
        case .ollamaMCPHost: return "mcphost --model ollama:qwen3"
        case .claudeDesktop, .cursor, .lmStudio, .geminiCLI, .other: return nil
        }
    }

    /// Text to paste into the client's configuration by hand.
    public func snippet(executable: String) -> String {
        switch format {
        case .json(let containerKey, _):
            return MCPClientConfig.prettyJSON([containerKey: [AppIdentity.claudeServerKey: entry(executable: executable)]])
        case .mcphost:
            return MCPClientConfig.prettyJSON(["mcpServers": [AppIdentity.claudeServerKey: entry(executable: executable)]])
        case .toml:
            return TOMLServerConfig.block(name: AppIdentity.claudeServerKey, command: executable, args: ["--stdio"])
        case nil:
            if self == .other {
                return "Command:   \(executable)\nArguments: --stdio\nTransport: stdio"
            }
            return MCPClientConfig.prettyJSON(["mcpServers": [AppIdentity.claudeServerKey: entry(executable: executable)]])
        }
    }

    /// The server entry for JSON-based configs.
    public func entry(executable: String) -> [String: Any] {
        switch format {
        case .mcphost:
            return ["type": "local", "command": [executable, "--stdio"]]
        case .json(_, true):
            return ["type": "stdio", "command": executable, "args": ["--stdio"]]
        default:
            return ["command": executable, "args": ["--stdio"]]
        }
    }

    /// Wraps a string in single quotes for zsh/bash.
    public static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Edits a client's config file so that only this server's entry changes.
public enum MCPClientConfig {
    public struct ConfigError: Error, CustomStringConvertible {
        public let description: String
    }

    public static func installing(_ client: MCPClient, into existing: Data?, executable: String) throws -> Data {
        switch client.format {
        case .json(let key, _):
            return try JSONServerConfig.installing(
                into: existing, containerKey: key, entry: client.entry(executable: executable), fileName: client.fileName)
        case .mcphost:
            return try JSONServerConfig.installing(
                into: existing, containerKey: "mcpServers", entry: client.entry(executable: executable),
                fileName: client.fileName, replaceEntry: true)
        case .toml:
            let text = existing.map { String(decoding: $0, as: UTF8.self) }
            return Data(TOMLServerConfig.installing(
                into: text, name: AppIdentity.claudeServerKey, command: executable, args: ["--stdio"]).utf8)
        case nil:
            throw ConfigError(description: "\(client.displayName) is set up with a Terminal command or by hand.")
        }
    }

    public static func removing(_ client: MCPClient, from existing: Data?) throws -> Data {
        switch client.format {
        case .json(let key, _):
            return try JSONServerConfig.removing(from: existing, containerKey: key, fileName: client.fileName)
        case .mcphost:
            return try JSONServerConfig.removing(from: existing, containerKey: "mcpServers", fileName: client.fileName)
        case .toml:
            let text = existing.map { String(decoding: $0, as: UTF8.self) } ?? ""
            return Data(TOMLServerConfig.removing(from: text, name: AppIdentity.claudeServerKey).utf8)
        case nil:
            throw ConfigError(description: "\(client.displayName) is set up with a Terminal command or by hand.")
        }
    }

    /// The executable currently configured for this server in the client's file, if any.
    public static func installedCommand(_ client: MCPClient, in data: Data?) -> String? {
        switch client.format {
        case .json(let key, _):
            return JSONServerConfig.installedCommand(in: data, containerKey: key)
        case .mcphost:
            return JSONServerConfig.installedCommand(in: data, containerKey: "mcpServers")
        case .toml:
            guard let data else { return nil }
            return TOMLServerConfig.installedCommand(
                in: String(decoding: data, as: UTF8.self), name: AppIdentity.claudeServerKey)
        case nil:
            return nil
        }
    }

    static func prettyJSON(_ object: [String: Any]) -> String {
        (try? JSONServerConfig.serialize(object)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func compactJSON(_ object: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

extension MCPClient {
    var fileName: String {
        relativeConfigPath.map { ($0 as NSString).lastPathComponent } ?? "configuration"
    }
}

/// JSON config files (`{"mcpServers": {...}}` and similar). Everything except this
/// server's entry is preserved. Files that are not plain JSON (for example JSON with
/// comments) are refused and left unchanged.
public enum JSONServerConfig {
    static func parse(_ data: Data?, fileName: String) throws -> [String: Any] {
        guard let data, !data.isEmpty,
            !String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return [:] }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw MCPClientConfig.ConfigError(
                description: "\(fileName) is not plain JSON (it may contain comments); it was left unchanged. "
                    + "Copy the snippet and add it by hand instead.")
        }
        guard let dictionary = object as? [String: Any] else {
            throw MCPClientConfig.ConfigError(
                description: "\(fileName) does not contain a JSON object; it was left unchanged.")
        }
        return dictionary
    }

    static func serialize(_ object: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(Data("\n".utf8))
        return data
    }

    /// Adds or updates this server's entry. Keys the user added by hand (for example
    /// `env`) are kept unless `replaceEntry` is set.
    public static func installing(
        into existing: Data?, containerKey: String, entry: [String: Any], fileName: String,
        replaceEntry: Bool = false
    ) throws -> Data {
        var root = try parse(existing, fileName: fileName)
        if root[containerKey] != nil, !(root[containerKey] is [String: Any]) {
            throw MCPClientConfig.ConfigError(
                description: "\"\(containerKey)\" in \(fileName) is not an object; the file was left unchanged.")
        }
        var servers = root[containerKey] as? [String: Any] ?? [:]
        var current = replaceEntry ? [:] : (servers[AppIdentity.claudeServerKey] as? [String: Any] ?? [:])
        for (key, value) in entry { current[key] = value }
        servers[AppIdentity.claudeServerKey] = current
        root[containerKey] = servers
        return try serialize(root)
    }

    public static func removing(from existing: Data?, containerKey: String, fileName: String) throws -> Data {
        var root = try parse(existing, fileName: fileName)
        if var servers = root[containerKey] as? [String: Any] {
            servers[AppIdentity.claudeServerKey] = nil
            root[containerKey] = servers
        }
        return try serialize(root)
    }

    public static func installedCommand(in data: Data?, containerKey: String) -> String? {
        guard let root = try? parse(data, fileName: ""),
            let servers = root[containerKey] as? [String: Any],
            let entry = servers[AppIdentity.claudeServerKey] as? [String: Any]
        else { return nil }
        if let command = entry["command"] as? String { return command }
        return (entry["command"] as? [Any])?.first as? String
    }
}

/// Minimal, line-based editing of `[mcp_servers.<name>]` tables in a TOML file. Only the
/// `command` and `args` keys of this server's table are written; comments, other tables
/// and keys the user added (for example `env` or timeouts) are kept.
public enum TOMLServerConfig {
    static func quoted(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    out += String(format: "\\u%04X", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    static func commandLine(_ command: String) -> String { "command = \(quoted(command))" }
    static func argsLine(_ args: [String]) -> String { "args = [\(args.map(quoted).joined(separator: ", "))]" }

    public static func block(name: String, command: String, args: [String]) -> String {
        "[mcp_servers.\(name)]\n\(commandLine(command))\n\(argsLine(args))\n"
    }

    /// The table name in a header line such as `[mcp_servers.x]` or `[ "mcp_servers" . "x" ]`,
    /// with quotes and whitespace removed, or nil for other lines.
    static func header(of line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), !trimmed.hasPrefix("[[") else { return nil }
        guard let close = trimmed.firstIndex(of: "]") else { return nil }
        let inner = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
        return inner.split(separator: ".", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .joined(separator: ".")
    }

    static func isTableHeader(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("[")
    }

    static func key(of line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("#"), let eq = trimmed.firstIndex(of: "=") else { return nil }
        return trimmed[..<eq].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    /// Range of lines (header included) that belongs to the table `table`.
    static func sectionRange(_ lines: [String], table: String) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { header(of: $0) == table }) else { return nil }
        var end = start + 1
        while end < lines.count, !isTableHeader(lines[end]) { end += 1 }
        return start..<end
    }

    /// Number of lines a `key = value` starting at `index` spans (multi-line arrays).
    static func valueSpan(_ lines: [String], at index: Int) -> Int {
        let line = lines[index]
        guard let eq = line.firstIndex(of: "=") else { return 1 }
        let value = line[line.index(after: eq)...]
        var depth = value.filter { $0 == "[" }.count - value.filter { $0 == "]" }.count
        var span = 1
        while depth > 0, index + span < lines.count {
            let next = lines[index + span]
            depth += next.filter { $0 == "[" }.count - next.filter { $0 == "]" }.count
            span += 1
        }
        return span
    }

    public static func installing(into existing: String?, name: String, command: String, args: [String]) -> String {
        let text = existing ?? ""
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let table = "mcp_servers.\(name)"
        guard let range = sectionRange(lines, table: table) else {
            var out = lines.joined(separator: "\n")
            if !out.isEmpty { out += out.hasSuffix("\n") ? "\n" : "\n\n" }
            return out + block(name: name, command: command, args: args)
        }
        var section = Array(lines[range])
        var body: [String] = [section.removeFirst()]
        var index = 0
        var wroteCommand = false
        var wroteArgs = false
        while index < section.count {
            let line = section[index]
            switch key(of: line) {
            case "command":
                body.append(commandLine(command))
                wroteCommand = true
                index += valueSpan(section, at: index)
            case "args":
                body.append(argsLine(args))
                wroteArgs = true
                index += valueSpan(section, at: index)
            default:
                body.append(line)
                index += 1
            }
        }
        if !wroteArgs { body.insert(argsLine(args), at: 1) }
        if !wroteCommand { body.insert(commandLine(command), at: 1) }
        lines.replaceSubrange(range, with: body)
        return lines.joined(separator: "\n") + "\n"
    }

    public static func removing(from text: String, name: String) -> String {
        var lines = text.components(separatedBy: "\n")
        let table = "mcp_servers.\(name)"
        var index = 0
        while index < lines.count {
            if let h = header(of: lines[index]), h == table || h.hasPrefix(table + ".") {
                var end = index + 1
                while end < lines.count, !isTableHeader(lines[end]) { end += 1 }
                // Comments right before the next table belong to that table.
                if end < lines.count {
                    while end > index + 1, lines[end - 1].trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                        end -= 1
                    }
                }
                // Remove only this server's lines, then collapse the blank line left behind.
                lines.removeSubrange(index..<end)
                if index > 0, index <= lines.count, lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty,
                    index == lines.count || lines[index].trimmingCharacters(in: .whitespaces).isEmpty
                {
                    lines.remove(at: index - 1)
                }
            } else {
                index += 1
            }
        }
        var out = lines.joined(separator: "\n")
        while out.hasSuffix("\n\n") { out.removeLast() }
        return out
    }

    public static func installedCommand(in text: String, name: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let range = sectionRange(lines, table: "mcp_servers.\(name)") else { return nil }
        for line in lines[range] where key(of: line) == "command" {
            guard let eq = line.firstIndex(of: "=") else { continue }
            return unquote(line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func unquote(_ value: String) -> String? {
        if value.hasPrefix("'") {
            let rest = value.dropFirst()
            return rest.firstIndex(of: "'").map { String(rest[..<$0]) }
        }
        guard value.hasPrefix("\"") else { return nil }
        var out = ""
        var escaping = false
        for character in value.dropFirst() {
            if escaping {
                switch character {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                default: out.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else if character == "\"" {
                return out
            } else {
                out.append(character)
            }
        }
        return nil
    }
}
