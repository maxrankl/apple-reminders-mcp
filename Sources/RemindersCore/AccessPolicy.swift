import Foundation

/// Enforces the safety configuration: list allowlist, read-only mode and the delete switch.
/// All checks are pure functions so they can be unit-tested without EventKit.
public struct AccessPolicy: Sendable {
    public let config: ServerConfig

    public init(config: ServerConfig) {
        self.config = config
    }

    /// A list is allowed when it passes every active restriction: the title allowlist
    /// (exact, case-sensitive match) and the id allowlist. No restriction → everything.
    public func isListAllowed(id: String, title: String) -> Bool {
        if let titles = config.allowedListTitles, !titles.contains(title) { return false }
        if let ids = config.allowedListIDs, !ids.contains(id) { return false }
        return true
    }

    public func isAllowed(_ list: ListRecord) -> Bool {
        isListAllowed(id: list.id, title: list.title)
    }

    public func visibleLists(_ lists: [ListRecord]) -> [ListRecord] {
        lists.filter(isAllowed)
    }

    public func isVisible(_ reminder: ReminderRecord) -> Bool {
        isListAllowed(id: reminder.listId, title: reminder.listTitle)
    }

    public func requireWritable(tool: String) throws {
        if config.readOnly {
            throw ToolError(
                .readOnly,
                "'\(tool)' is disabled because the server runs in read-only mode "
                    + "(set in the Reminders MCP app or with \(EnvironmentConfig.readOnlyVariable)=1).")
        }
    }

    /// True when MCP clients may not change this list: global read-only or the list's own switch.
    public func isReadOnly(_ list: ListRecord) -> Bool {
        config.readOnly || config.readOnlyListIDs.contains(list.id)
    }

    public func requireWritable(_ list: ListRecord) throws {
        if config.readOnlyListIDs.contains(list.id) {
            throw ToolError(
                .readOnly,
                "The list '\(list.title)' is read-only for MCP clients (set in the Reminders MCP app). "
                    + "Reading it works; ask the user to allow changes or use another list.")
        }
    }

    public func requireDeleteAllowed() throws {
        try requireWritable(tool: "delete_reminder")
        if !config.allowDelete {
            throw ToolError(
                .deleteDisabled,
                "Deleting reminders is disabled. The user can enable 'Allow deleting reminders' in the "
                    + "Reminders MCP app (unless \(EnvironmentConfig.allowDeleteVariable)=0 is set).")
        }
    }

    /// Resolves a list reference (list id or exact title) against all lists, then applies
    /// the allowlist. A list outside the allowlist is rejected, even when referenced by id.
    public func resolveList(_ reference: String, in lists: [ListRecord]) throws -> ListRecord {
        let ref = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty else {
            throw ToolError(.invalidArgument, "'list' must not be empty.")
        }

        var candidates = lists.filter { $0.id == ref }
        if candidates.isEmpty {
            candidates = lists.filter { $0.title == ref }
        }
        if candidates.isEmpty {
            let lowered = ref.lowercased()
            candidates = lists.filter { $0.title.lowercased() == lowered }
        }

        let allowed = candidates.filter(isAllowed)
        if allowed.isEmpty {
            if !candidates.isEmpty {
                throw ToolError(
                    .listNotAllowed,
                    "The list '\(ref)' is not among the lists this server may access.")
            }
            let names = visibleLists(lists).map(\.title).sorted()
            throw ToolError(
                .notFound,
                "No list named '\(ref)'. Available lists: "
                    + (names.isEmpty ? "<none>" : names.joined(separator: ", ")))
        }
        if allowed.count > 1 {
            let detail = allowed.map { "\($0.title) [\($0.sourceTitle)] id=\($0.id)" }
                .joined(separator: "; ")
            throw ToolError(
                .ambiguousList,
                "More than one list is called '\(ref)'. Pass the list id instead: \(detail)")
        }
        return allowed[0]
    }
}
