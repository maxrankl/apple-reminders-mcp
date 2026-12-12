#if os(macOS)
import Foundation
import RemindersCore

/// Remembers which build of the app the background service was registered for.
///
/// launchd keeps a launch constraint (the "LWCR") for the executable that was registered. When
/// the app is replaced by a new build (ad-hoc signed, so a new code hash), launchd refuses to
/// spawn the agent ("spawn failed", exit code 78 EX_CONFIG) and MCP clients hang. Registering
/// the service again for the new build fixes it, so the app does that automatically when it
/// sees that the build changed.
public enum AgentRegistration {
    static let defaultsKey = "agent.registeredBuild"

    /// Code hashes of the running executable (all architecture slices), plus the version.
    public static func currentFingerprint() -> String {
        let executable = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
        let hashes = SigningInfo.cdHashes(path: executable).sorted()
        return AppIdentity.version + ":" + (hashes.isEmpty ? "unsigned" : hashes.joined(separator: ","))
    }

    /// True when the service was registered for a different build, or it's unknown for which.
    public static func isStale(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: defaultsKey) != currentFingerprint()
    }

    public static func markRegistered(_ defaults: UserDefaults = .standard) {
        defaults.set(currentFingerprint(), forKey: defaultsKey)
    }

    public static func forget(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
#endif
