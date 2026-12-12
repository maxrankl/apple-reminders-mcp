import Foundation

/// Enforces the safety configuration: list allowlist, read-only mode and the delete switch.
/// All checks are pure functions so they can be unit-tested without EventKit.
public struct AccessPolicy: Sendable {
    public let config: ServerConfig

    public init(config: ServerConfig) {
        self.config = config
    }

    /// Exact (case-sensitive) title match against the allowlist. No allowlist → everything.
    public func isListAllowed(title: String) -> Bool {
        guard let allowed = config.allowedLists else { return true }
        return allowed.contains(title)
    }

    public func visibleLists(_ lists: [ListRecord]) -> [ListRecord] {
        lists.filter { isListAllowed(title: $0.title) }
    }

    public func isVisible(_ reminder: ReminderRecord) -> Bool {
        isListAllowed(title: reminder.listTitle)
    }

    public func requireWritable(tool: String) throws {
        if config.readOnly {
            throw ToolError(
                .readOnly,
                "'\(tool)' is disabled because the server runs in read-only mode "
                    + "(\(ServerConfig.readOnlyVariable)=1).")
        }
    }

    public func requireDeleteAllowed() throws {
        try requireWritable(tool: "delete_reminder")
        if !config.allowDelete {
            throw ToolError(
                .deleteDisabled,
                "Deleting reminders is disabled. Set \(ServerConfig.allowDeleteVariable)=1 to enable "
                    + "delete_reminder.")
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

        let allowed = candidates.filter { isListAllowed(title: $0.title) }
        if allowed.isEmpty {
            if !candidates.isEmpty {
                throw ToolError(
                    .listNotAllowed,
                    "The list '\(ref)' is not in the allowlist (\(ServerConfig.listsVariable)).")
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
