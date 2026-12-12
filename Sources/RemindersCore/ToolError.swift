import Foundation

/// An error that is reported back to the MCP client as a tool result with `isError: true`.
/// Every failure mode of every tool maps to one of these codes; nothing crashes the server.
public struct ToolError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Code: String, Sendable, Codable {
        case accessDenied = "access_denied"
        case readOnly = "read_only"
        case deleteDisabled = "delete_disabled"
        case listNotAllowed = "list_not_allowed"
        case listNotWritable = "list_not_writable"
        case ambiguousList = "ambiguous_list"
        case notFound = "not_found"
        case invalidArgument = "invalid_argument"
        case confirmationMismatch = "confirmation_mismatch"
        case unknownTool = "unknown_tool"
        case storeError = "store_error"
    }

    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code.rawValue): \(message)" }

    /// The user-facing hint for permission problems. Names the exact System Settings pane.
    public static let permissionHint =
        "Open the Reminders MCP app and click 'Grant access…', or allow Reminders MCP in System "
        + "Settings > Privacy & Security > Reminders. If you run the server with "
        + "REMINDERS_MCP_DIRECT=1, the app that launches it (for example Terminal) needs the "
        + "permission instead; trigger the prompt from there with: reminders-mcp --authorize"

    public static func accessDenied(status: AuthorizationState) -> ToolError {
        let reason: String
        switch status {
        case .denied:
            reason = "Access to Reminders was denied."
        case .restricted:
            reason = "Access to Reminders is restricted on this Mac (for example by a configuration profile or Screen Time)."
        case .writeOnly:
            reason = "Only write-only access to Reminders was granted; this server needs full access."
        case .notDetermined:
            reason = "Access to Reminders has not been granted yet (no permission decision recorded)."
        case .fullAccess:
            reason = "Access to Reminders failed unexpectedly."
        case .unknown:
            reason = "Access to Reminders is in an unknown state."
        }
        return ToolError(.accessDenied, "\(reason) \(permissionHint)")
    }
}

/// Platform-independent mirror of EventKit's authorization status for reminders.
public enum AuthorizationState: String, Sendable, Codable, Equatable {
    case notDetermined = "not_determined"
    case restricted
    case denied
    case writeOnly = "write_only"
    case fullAccess = "full_access"
    case unknown

    public var allowsReading: Bool { self == .fullAccess }
}
