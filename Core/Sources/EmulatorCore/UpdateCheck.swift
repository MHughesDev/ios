import Foundation

/// A version `MAJOR.MINOR.PATCH`, optionally with a `-prerelease` part. Release tags are `v<version>`.
public struct SemanticVersion: Equatable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    /// Parses `1.2.3`, `v1.2.3` and `1.2.3-rc.1` (build metadata after `+` is ignored). Anything else is nil.
    public init?(_ text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if rest.hasPrefix("v") { rest = rest.dropFirst() }
        if let plus = rest.firstIndex(of: "+") { rest = rest[..<plus] }
        var pre: String?
        if let dash = rest.firstIndex(of: "-") {
            pre = String(rest[rest.index(after: dash)...])
            rest = rest[..<dash]
            if pre?.isEmpty == true { return nil }
        }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            part.allSatisfy({ $0.isASCII && $0.isNumber }) ? Int(part) : nil
        }
        guard numbers.count == 3 else { return nil }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2], prerelease: pre)
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.map { "\(core)-\($0)" } ?? core
    }

    public static func < (a: SemanticVersion, b: SemanticVersion) -> Bool {
        let (x, y) = ([a.major, a.minor, a.patch], [b.major, b.minor, b.patch])
        if x != y { return x.lexicographicallyPrecedes(y) }
        switch (a.prerelease, b.prerelease) {
        case (nil, _): return false  // a release is newer than its prereleases
        case (_?, nil): return true
        case let (p?, q?): return p.compare(q, options: .numeric) == .orderedAscending
        }
    }
}

/// What the update check needs to know about a GitHub release.
public struct ReleaseInfo: Equatable, Sendable {
    public let version: SemanticVersion
    public let tag: String
    /// The release's page on github.com. The notice opens this; the app never downloads anything itself.
    public let pageURL: URL
    public let dmgURL: URL?
    public let notes: String
}

public enum UpdateStatus: Equatable, Sendable {
    case upToDate(SemanticVersion)
    case available(current: SemanticVersion, latest: ReleaseInfo)
    case failed(String)
}

public struct HTTPResult: Sendable {
    public let statusCode: Int
    public let body: Data
    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Where the update check gets its answer. The app uses `URLSession`; the tests use a fake.
public protocol HTTPSource: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResult
}

/// Compares the running version with the latest GitHub release and says what to show. It reads one releases listing
/// and nothing else: it never downloads a build, and never installs one.
///
/// The repository also tags the UI runner (`runner-v<version>`); only `v<version>` tags are app releases, so the
/// listing is filtered rather than asking GitHub for "latest".
public struct UpdateChecker: Sendable {
    public let source: HTTPSource
    public let repository: String

    public init(source: HTTPSource, repository: String = "MHughesDev/ios") {
        self.source = source
        self.repository = repository
    }

    public var releasesURL: URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=30")!
    }

    private struct Entry: Decodable {
        struct Asset: Decodable {
            let name: String
            let url: URL
            enum CodingKeys: String, CodingKey { case name, url = "browser_download_url" }
        }
        let tag: String
        let page: URL
        let draft: Bool?
        let prerelease: Bool?
        let body: String?
        let assets: [Asset]?
        enum CodingKeys: String, CodingKey {
            case tag = "tag_name", page = "html_url", draft, prerelease, body, assets
        }
    }

    /// The newest published app release in a releases listing, or nil.
    public static func latest(in data: Data) throws -> ReleaseInfo? {
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        var best: ReleaseInfo?
        for entry in entries where entry.draft != true && entry.prerelease != true {
            guard entry.tag.hasPrefix("v"), let version = SemanticVersion(entry.tag), version.prerelease == nil
            else { continue }
            if let best, best.version >= version { continue }
            let dmg = entry.assets?.first { $0.name.hasSuffix(".dmg") }?.url
            best = ReleaseInfo(
                version: version, tag: entry.tag, pageURL: entry.page, dmgURL: dmg, notes: entry.body ?? "")
        }
        return best
    }

    public func check(current: String = EmulatorVersion.current) async -> UpdateStatus {
        guard let running = SemanticVersion(current) else { return .failed("unreadable running version \"\(current)\"") }
        let result: HTTPResult
        do {
            result = try await source.get(
                releasesURL,
                headers: ["Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"])
        } catch {
            return .failed("could not reach GitHub: \(error.localizedDescription)")
        }
        guard (200..<300).contains(result.statusCode) else {
            return .failed("GitHub answered HTTP \(result.statusCode)")
        }
        let latest: ReleaseInfo?
        do { latest = try Self.latest(in: result.body) } catch { return .failed("unreadable release list") }
        guard let latest, latest.version > running else { return .upToDate(running) }
        return .available(current: running, latest: latest)
    }
}
