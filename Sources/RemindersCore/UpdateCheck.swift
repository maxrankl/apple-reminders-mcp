import Foundation

/// The opt-in "Check for updates" button in the settings app. Only the app makes this one
/// request, and only when the user clicks the button; the MCP bridge and the background agent
/// never touch the network. Nothing is downloaded or installed: a newer release is opened in
/// the browser.
///
/// This file holds the pure logic (version comparison, parsing GitHub's answer) so it can be
/// unit-tested; the request itself lives in the app.
public enum UpdateCheck {
    public static let repository = "maxrankl/apple-reminders-mcp"
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!

    public struct Outcome: Equatable, Sendable {
        public let latestVersion: String
        public let isNewer: Bool
        /// The release page to open. Always on github.com in this repository.
        public let page: URL
    }

    /// Reads GitHub's `releases/latest` answer (`tag_name`, `html_url`) and compares the tag
    /// with `currentVersion`.
    public static func evaluate(_ data: Data, currentVersion: String) throws -> Outcome {
        struct Release: Decodable {
            let tag_name: String
            let html_url: String?
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let latest = numbers(release.tag_name) else {
            throw ToolError(.invalidArgument, "The latest release tag '\(release.tag_name)' is not a version number.")
        }
        let newer = numbers(currentVersion).map { compare(latest, $0) > 0 } ?? true
        return Outcome(
            latestVersion: latest.map(String.init).joined(separator: "."), isNewer: newer,
            page: release.html_url.flatMap(trustedPage) ?? releasesPage)
    }

    /// "v1.2.3", "1.2" or "1.2.3-beta.1" → [1, 2, 3] / [1, 2]; pre-release suffixes are ignored.
    public static func numbers(_ version: String) -> [Int]? {
        var text = version.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let dash = text.firstIndex(where: { $0 == "-" || $0 == "+" }) { text = String(text[..<dash]) }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        return parts.map { $0! }
    }

    /// Compares version numbers component by component; missing components count as 0.
    public static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// Only open pages of this repository on github.com, whatever the answer says.
    static func trustedPage(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host == "github.com",
            url.path.hasPrefix("/\(repository)/releases/")
        else { return nil }
        return url
    }
}
