import Foundation

/// The effective safety configuration for one tool call.
///
/// It is the combination of two optional sources:
/// - environment variables of the MCP process (set in the MCP client's config), and
/// - the settings made in the Reminders MCP app.
///
/// The combination is always the stricter one. When app settings exist (the normal case, and
/// always in the background agent), they are the ceiling: the environment is supplied by
/// whichever process starts the bridge, so it can only take permissions away, never add them.
/// Only without app settings (direct mode outside the app bundle, demo) can the environment
/// switch delete on.
public struct ServerConfig: Sendable, Equatable, Codable {
    /// Allowed list titles (exact match). `nil` = no title restriction.
    public var allowedListTitles: Set<String>?
    /// Allowed list ids (calendarIdentifier). `nil` = no id restriction.
    public var allowedListIDs: Set<String>?
    public var readOnly: Bool
    public var allowDelete: Bool
    /// Lists (calendarIdentifier) that MCP clients may read but not change.
    public var readOnlyListIDs: Set<String>

    public init(
        allowedListTitles: Set<String>? = nil, allowedListIDs: Set<String>? = nil,
        readOnly: Bool = false, allowDelete: Bool = false, readOnlyListIDs: Set<String> = []
    ) {
        self.allowedListTitles = allowedListTitles
        self.allowedListIDs = allowedListIDs
        self.readOnly = readOnly
        self.allowDelete = allowDelete
        self.readOnlyListIDs = readOnlyListIDs
    }

    public var hasListRestriction: Bool { allowedListTitles != nil || allowedListIDs != nil }

    /// Combines environment and app settings. `app == nil` means "no app settings"
    /// (direct mode, e.g. when run without the app).
    public static func effective(environment env: EnvironmentConfig, app: AppSettings?) -> ServerConfig {
        let appIDs: Set<String>? = (app?.restrictLists ?? false) ? Set(app?.allowedListIDs ?? []) : nil
        let readOnly = (env.readOnly ?? false) || (app?.readOnly ?? false)
        var allowDelete: Bool
        if let app {
            allowDelete = app.allowDelete
        } else {
            allowDelete = env.allowDelete ?? false
        }
        if env.allowDelete == false { allowDelete = false }
        if readOnly { allowDelete = false }
        return ServerConfig(
            allowedListTitles: env.allowedListTitles,
            allowedListIDs: appIDs,
            readOnly: readOnly,
            allowDelete: allowDelete,
            readOnlyListIDs: Set(app?.readOnlyListIDs ?? []))
    }

    /// One-line human-readable summary for logs.
    public var summary: String {
        func describe(_ set: Set<String>?) -> String {
            guard let set else { return "<any>" }
            return set.isEmpty ? "<none>" : set.sorted().joined(separator: ", ")
        }
        return "list_titles=\(describe(allowedListTitles)) list_ids=\(describe(allowedListIDs)) "
            + "readonly=\(readOnly) readonly_lists=\(readOnlyListIDs.count) allow_delete=\(allowDelete)"
    }
}

/// Safety settings from environment variables. `nil` = variable not set.
///
/// - `REMINDERS_MCP_LISTS`: comma-separated allowlist of list titles. If the variable is set
///   but contains no names (e.g. `""`), no list is accessible (fail closed).
/// - `REMINDERS_MCP_READONLY=1`: disables every write tool.
/// - `REMINDERS_MCP_ALLOW_DELETE=0` forces `delete_reminder` off even if the app allows it.
///   `=1` only has an effect when there are no app settings (direct mode without the app).
public struct EnvironmentConfig: Sendable, Equatable, Codable {
    public static let listsVariable = "REMINDERS_MCP_LISTS"
    public static let readOnlyVariable = "REMINDERS_MCP_READONLY"
    public static let allowDeleteVariable = "REMINDERS_MCP_ALLOW_DELETE"

    public var allowedListTitles: Set<String>?
    public var readOnly: Bool?
    public var allowDelete: Bool?
    /// Problems found while parsing (logged to stderr at startup).
    public var warnings: [String]

    public init(
        allowedListTitles: Set<String>? = nil, readOnly: Bool? = nil, allowDelete: Bool? = nil,
        warnings: [String] = []
    ) {
        self.allowedListTitles = allowedListTitles
        self.readOnly = readOnly
        self.allowDelete = allowDelete
        self.warnings = warnings
    }

    public static func from(_ environment: [String: String] = ProcessInfo.processInfo.environment)
        -> EnvironmentConfig
    {
        var warnings: [String] = []
        var titles: Set<String>? = nil
        if let raw = environment[listsVariable] {
            let names = parseListNames(raw)
            if names.isEmpty {
                warnings.append(
                    "\(listsVariable) is set but contains no list names; no list will be accessible. "
                        + "Remove the variable to lift this restriction.")
            }
            titles = names
        }
        return EnvironmentConfig(
            allowedListTitles: titles,
            readOnly: parseFlag(environment[readOnlyVariable], name: readOnlyVariable, warnings: &warnings),
            allowDelete: parseFlag(
                environment[allowDeleteVariable], name: allowDeleteVariable, warnings: &warnings),
            warnings: warnings)
    }

    /// Splits a comma-separated list, trims whitespace, drops empty entries.
    public static func parseListNames(_ raw: String) -> Set<String> {
        Set(
            raw.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
    }

    /// 1/true/yes/on → true, 0/false/no/off → false, unset or empty → nil.
    /// Unrecognised values are treated as "not set" with a warning, except for
    /// read-only, where an unrecognised value fails safe (read-only on).
    static func parseFlag(_ raw: String?, name: String, warnings: inout [String]) -> Bool? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "": return nil
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default:
            if name == readOnlyVariable {
                warnings.append("\(name)=\(raw) is not recognised (use 1 or 0); treating it as 1.")
                return true
            }
            warnings.append("\(name)=\(raw) is not recognised (use 1 or 0); ignoring it.")
            return nil
        }
    }
}

/// Settings made in the Reminders MCP app (persisted in its user defaults).
public struct AppSettings: Sendable, Equatable, Codable {
    /// When true, only lists in `allowedListIDs` are accessible.
    public var restrictLists: Bool
    public var allowedListIDs: [String]
    public var readOnly: Bool
    public var allowDelete: Bool
    /// Lists MCP clients may read but not change (added in 0.2; missing in older settings).
    public var readOnlyListIDs: [String]

    /// Privacy-first defaults: restricted to no lists until the user picks some.
    public static let initial = AppSettings(
        restrictLists: true, allowedListIDs: [], readOnly: false, allowDelete: false)

    public init(
        restrictLists: Bool, allowedListIDs: [String], readOnly: Bool, allowDelete: Bool,
        readOnlyListIDs: [String] = []
    ) {
        self.restrictLists = restrictLists
        self.allowedListIDs = allowedListIDs
        self.readOnly = readOnly
        self.allowDelete = allowDelete
        self.readOnlyListIDs = readOnlyListIDs
    }

    enum CodingKeys: String, CodingKey {
        case restrictLists, allowedListIDs, readOnly, allowDelete, readOnlyListIDs
    }

    /// Settings saved by 0.1 lack `readOnlyListIDs`; they must still load instead of falling
    /// back to the defaults (which would hide every list).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restrictLists = try c.decode(Bool.self, forKey: .restrictLists)
        allowedListIDs = try c.decode([String].self, forKey: .allowedListIDs)
        readOnly = try c.decode(Bool.self, forKey: .readOnly)
        allowDelete = try c.decode(Bool.self, forKey: .allowDelete)
        readOnlyListIDs = try c.decodeIfPresent([String].self, forKey: .readOnlyListIDs) ?? []
    }

    public static let defaultsKey = "settings.v1"

    public static func load(from defaults: UserDefaults) -> AppSettings {
        guard let data = defaults.data(forKey: defaultsKey),
            let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return .initial }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// What MCP clients may do with one list, as chosen in the app.
public enum ListAccess: String, CaseIterable, Sendable {
    /// Invisible to every tool.
    case hidden
    /// Visible, but no tool may change it.
    case read
    /// Visible and changeable (subject to the global read-only and delete switches).
    case readWrite

    public var label: String {
        switch self {
        case .hidden: return "Hidden"
        case .read: return "Read"
        case .readWrite: return "Read & write"
        }
    }
}

extension AppSettings {
    /// The access level stored for a list.
    public func access(for id: String) -> ListAccess {
        if restrictLists && !allowedListIDs.contains(id) { return .hidden }
        return readOnlyListIDs.contains(id) ? .read : .readWrite
    }

    /// The app no longer shows a global read-only switch: access is set per list. Settings
    /// from before keep their meaning by turning every visible list into Read. Returns true if
    /// anything changed. Needs the ids of all lists, because without the list restriction
    /// every list is visible.
    @discardableResult
    public mutating func migrateGlobalReadOnly(allListIDs: [String]) -> Bool {
        guard readOnly else { return false }
        let visible = restrictLists ? allowedListIDs : allListIDs
        readOnlyListIDs = Set(readOnlyListIDs).union(visible).sorted()
        readOnly = false
        return true
    }

    /// Sets the access of several lists at once. `allListIDs` are the ids of every list the
    /// app currently shows: hiding a list while "only allow the selected lists" is off turns
    /// that switch on and keeps every other list as visible as it was.
    public mutating func setAccess(_ access: ListAccess, for ids: [String], allListIDs: [String]) {
        guard !ids.isEmpty else { return }
        var allowed = Set(allowedListIDs)
        var readOnlyIDs = Set(readOnlyListIDs)
        if access == .hidden && !restrictLists {
            restrictLists = true
            allowed = Set(allListIDs)
        }
        for id in ids {
            switch access {
            case .hidden:
                allowed.remove(id)
                readOnlyIDs.remove(id)
            case .read:
                allowed.insert(id)
                readOnlyIDs.insert(id)
            case .readWrite:
                allowed.insert(id)
                readOnlyIDs.remove(id)
            }
        }
        allowedListIDs = allowed.sorted()
        readOnlyListIDs = readOnlyIDs.sorted()
    }
}
