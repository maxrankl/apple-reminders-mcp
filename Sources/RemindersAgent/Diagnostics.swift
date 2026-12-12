#if os(macOS)
import Foundation
import RemindersCore
import Security
import ServiceManagement

/// Code-signing details of an executable or bundle (public Security framework API).
public struct SigningInfo: CustomStringConvertible {
    public let identifier: String?
    public let teamID: String?
    public let isAdHoc: Bool
    public let isValid: Bool

    public static func read(path: String) -> SigningInfo? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode) == errSecSuccess,
            let code = staticCode
        else { return nil }
        var rawInfo: CFDictionary?
        guard
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &rawInfo)
                == errSecSuccess,
            let info = rawInfo as? [String: Any]
        else { return nil }
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let valid = SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess
        return SigningInfo(
            identifier: info[kSecCodeInfoIdentifier as String] as? String,
            teamID: info[kSecCodeInfoTeamIdentifier as String] as? String,
            isAdHoc: flags & 0x0002 != 0,  // kSecCodeSignatureAdhoc
            isValid: valid)
    }

    /// The code directory hash (hex) of every architecture slice of the executable at `path`.
    /// A universal binary has one per slice; which one a process runs depends on how it was
    /// started (e.g. under Rosetta), so all of them are accepted.
    public static func cdHashes(path: String) -> [String] {
        let url = URL(fileURLWithPath: path) as CFURL
        var hashes: [String] = []
        for arch in ["arm64", "x86_64"] {
            var staticCode: SecStaticCode?
            let attributes = [kSecCodeAttributeArchitecture as String: arch] as CFDictionary
            guard SecStaticCodeCreateWithPathAndAttributes(url, [], attributes, &staticCode) == errSecSuccess,
                let code = staticCode
            else { continue }
            var rawInfo: CFDictionary?
            guard SecCodeCopySigningInformation(code, [], &rawInfo) == errSecSuccess,
                let info = rawInfo as? [String: Any],
                let hash = info[kSecCodeInfoUnique as String] as? Data
            else { continue }
            let hex = hash.map { String(format: "%02x", $0) }.joined()
            if !hashes.contains(hex) { hashes.append(hex) }
        }
        return hashes
    }

    public var description: String {
        "identifier=\(identifier ?? "none") team=\(teamID ?? "none") adhoc=\(isAdHoc) valid=\(isValid)"
    }
}

/// Registration state of the on-demand background agent.
public struct ServiceStatus: CustomStringConvertible {
    public let status: SMAppService.Status

    public static func current() -> ServiceStatus {
        ServiceStatus(status: SMAppService.agent(plistName: AppIdentity.launchAgentPlistName).status)
    }

    public var description: String {
        switch status {
        case .enabled: return "enabled"
        case .requiresApproval: return "waiting for approval in Login Items & Extensions"
        case .notRegistered: return "not registered (turn on 'Allow MCP clients to connect')"
        case .notFound: return "not found (the app bundle or its LaunchAgents plist is missing)"
        @unknown default: return "unknown (\(status.rawValue))"
        }
    }
}

/// Collects everything needed to debug the bridge → agent connection, without Terminal.
public enum Diagnostics {
    public static func collect() async -> String {
        var lines: [String] = []
        let bundlePath = Bundle.main.bundlePath
        let executable = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]

        lines.append("Reminders MCP \(AppIdentity.version) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("App location: \(bundlePath)")
        if bundlePath.contains("/AppTranslocation/") {
            lines.append(
                "PROBLEM: the app runs from a temporary, randomised location (App Translocation). "
                    + "Quit it, move it to /Applications with Finder, and open it from there.")
        } else if !bundlePath.hasPrefix("/Applications/") {
            lines.append("NOTE: the app is not in /Applications.")
        }
        lines.append(
            "Background service registered for this build: \(AgentRegistration.isStale() ? "NO (or unknown)" : "yes")")
        if hasQuarantine(bundlePath) {
            lines.append("NOTE: the app still carries the download quarantine flag.")
        }
        lines.append("Code signature: \(SigningInfo.read(path: bundlePath)?.description ?? "unreadable")")
        lines.append("XPC peer requirement: \(XPCSecurity.requirement ?? "none")")

        let plist = URL(fileURLWithPath: bundlePath)
            .appendingPathComponent("Contents/Library/LaunchAgents/\(AppIdentity.launchAgentPlistName)")
        lines.append(
            "LaunchAgent plist in bundle: \(FileManager.default.fileExists(atPath: plist.path) ? "present" : "MISSING")")
        lines.append("Background service: \(ServiceStatus.current().description)")

        switch await AgentClient().ping() {
        case .success(let version):
            lines.append("Connection test: OK, the background service answered (version \(version)).")
        case .failure(let error):
            lines.append("Connection test: FAILED: \(error.domain) \(error.code) (\(error.localizedDescription))")
        }

        lines.append("")
        lines.append("launchd job (launchctl print, read-only):")
        let job = launchctlPrint()
        lines.append(job)
        if job.contains("spawn failed") || job.contains("exit code = 78") {
            lines.append(
                "PROBLEM: launchd can't start the background service, usually because it is still "
                    + "registered for an older build of the app. Click 'Re-register background service' "
                    + "(the app also does this by itself after an update), then 'Test connection'.")
        }
        lines.append("")
        lines.append("Last log lines (\(Log.fileURL.path)):")
        lines.append(Log.tail(lines: 30))
        lines.append("")
        lines.append("Executable: \(executable)")
        return lines.joined(separator: "\n")
    }

    static func hasQuarantine(_ path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
    }

    /// Read-only query of the launchd job, filtered to the lines that matter. This is the only
    /// external command the project runs, and only when the user asks for diagnostics.
    static func launchctlPrint() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "gui/\(getuid())/\(AppIdentity.machServiceName)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return "  (could not run launchctl: \(error.localizedDescription))"
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        if process.terminationStatus != 0 {
            return "  job not loaded in launchd: " + text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let keys = ["state", "program", "path", "last exit", "runs", "pid", "spawn", "job state", "bundle id", "immediate reason"]
        let relevant = text.split(separator: "\n").filter { line in
            let lower = line.lowercased()
            return keys.contains { lower.contains($0) }
        }
        return relevant.prefix(20).map { "  " + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
    }
}
#endif
