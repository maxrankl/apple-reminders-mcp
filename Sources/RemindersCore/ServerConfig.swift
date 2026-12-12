import Foundation

/// Safety configuration read from environment variables at startup.
///
/// - `REMINDERS_MCP_LISTS`: comma-separated allowlist of list titles. Unset means all lists.
///   If the variable is set but contains no names (e.g. `""` or `" , "`), no list is
///   allowed at all (fail closed) and a warning is logged.
/// - `REMINDERS_MCP_READONLY=1`: disables every write tool.
/// - `REMINDERS_MCP_ALLOW_DELETE=1`: enables `delete_reminder` (off by default).
public struct ServerConfig: Sendable, Equatable {
    public static let listsVariable = "REMINDERS_MCP_LISTS"
    public static let readOnlyVariable = "REMINDERS_MCP_READONLY"
    public static let allowDeleteVariable = "REMINDERS_MCP_ALLOW_DELETE"

    /// `nil` means every list is allowed.
    public var allowedLists: Set<String>?
    public var readOnly: Bool
    public var allowDelete: Bool
    /// Problems found while parsing the environment (logged to stderr at startup).
    public var warnings: [String]

    public init(
        allowedLists: Set<String>? = nil, readOnly: Bool = false, allowDelete: Bool = false,
        warnings: [String] = []
    ) {
        self.allowedLists = allowedLists
        self.readOnly = readOnly
        self.allowDelete = allowDelete
        self.warnings = warnings
    }

    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ServerConfig {
        var warnings: [String] = []

        var allowed: Set<String>? = nil
        if let raw = environment[listsVariable] {
            let names = parseListNames(raw)
            if names.isEmpty {
                warnings.append(
                    "\(listsVariable) is set but contains no list names; no list will be accessible. "
                        + "Unset the variable to allow all lists.")
            }
            allowed = names
        }

        let readOnly = parseFlag(environment[readOnlyVariable], name: readOnlyVariable, warnings: &warnings)
        let allowDelete = parseFlag(
            environment[allowDeleteVariable], name: allowDeleteVariable, warnings: &warnings)

        return ServerConfig(
            allowedLists: allowed, readOnly: readOnly, allowDelete: allowDelete, warnings: warnings)
    }

    /// Splits a comma-separated list, trims whitespace, drops empty entries.
    public static func parseListNames(_ raw: String) -> Set<String> {
        Set(
            raw.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
    }

    /// Accepts 1/true/yes/on as enabled and 0/false/no/off/empty as disabled.
    /// Anything else is treated as disabled, with a warning.
    static func parseFlag(_ raw: String?, name: String, warnings: inout [String]) -> Bool {
        guard let raw else { return false }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on": return true
        case "", "0", "false", "no", "off": return false
        default:
            warnings.append("\(name)=\(raw) is not recognised (use 1 or 0); treating it as off.")
            return false
        }
    }

    /// One-line human-readable summary for the startup log.
    public var summary: String {
        let lists = allowedLists.map { $0.isEmpty ? "<none>" : $0.sorted().joined(separator: ", ") } ?? "<all>"
        return "lists=\(lists) readonly=\(readOnly) allow_delete=\(allowDelete)"
    }
}
