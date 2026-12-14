import Foundation

public enum RunnerArtifactError: Error, Equatable, CustomStringConvertible {
    case notFound([String])
    case invalid(String)

    public var description: String {
        switch self {
        case .notFound(let searched):
            return "the iOS UI runner build was not found (looked in: \(searched.joined(separator: ", "))). "
                + "See \"Where the runner build is found\" in the README."
        case .invalid(let why): return "the iOS UI runner build is not usable: \(why)"
        }
    }
}

/// An unpacked UI runner release (`runner/scripts/build-release.sh`): `manifest.json`, `DeviceLabRunner.xctestrun`
/// and `Release-iphonesimulator/*.app`.
public struct RunnerArtifact: Equatable, Sendable {
    public struct Manifest: Codable, Equatable, Sendable {
        public var name: String
        public var version: String
        public var `protocol`: String
        public var platform: String
        public var minIOS: String?
        public var xctestrun: String
        public var test: String

        enum CodingKeys: String, CodingKey {
            case name, version, `protocol`, platform, xctestrun, test
            case minIOS = "min_ios"
        }
    }

    public static let protocolName = "devicelab-guest/1"
    public static let productsDirectory = "Release-iphonesimulator"

    public var directory: URL
    public var manifest: Manifest

    public var xctestrun: URL { directory.appendingPathComponent(manifest.xctestrun) }

    /// The `.app` bundles to install into each simulator: the test runner and its host app.
    public func apps() throws -> [URL] {
        let products = directory.appendingPathComponent(Self.productsDirectory, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: products.path)) ?? []
        let apps = names.filter { $0.hasSuffix(".app") }.sorted().map { products.appendingPathComponent($0, isDirectory: true) }
        if apps.isEmpty { throw RunnerArtifactError.invalid("\(products.path) holds no .app bundle") }
        return apps
    }

    /// Reads and checks one unpacked archive directory.
    public static func load(directory: URL) throws -> RunnerArtifact {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else {
            throw RunnerArtifactError.invalid("\(manifestURL.path) is missing")
        }
        let manifest: Manifest
        do { manifest = try JSONDecoder().decode(Manifest.self, from: data) } catch {
            throw RunnerArtifactError.invalid("manifest.json does not decode: \(error)")
        }
        guard manifest.name == "devicelab-ios-runner", manifest.platform == "iphonesimulator" else {
            throw RunnerArtifactError.invalid("manifest.json is not a devicelab-ios-runner simulator build")
        }
        guard manifest.protocol == protocolName else {
            throw RunnerArtifactError.invalid("the runner speaks \(manifest.protocol), not \(protocolName)")
        }
        // The manifest names files inside the archive: refuse a path that leaves it.
        guard !manifest.xctestrun.contains("/"), !manifest.xctestrun.hasPrefix(".") else {
            throw RunnerArtifactError.invalid("manifest.json names an .xctestrun outside the archive")
        }
        let artifact = RunnerArtifact(directory: directory, manifest: manifest)
        guard FileManager.default.fileExists(atPath: artifact.xctestrun.path) else {
            throw RunnerArtifactError.invalid("\(artifact.xctestrun.path) is missing")
        }
        _ = try artifact.apps()
        return artifact
    }

    /// Where the runner build is looked for, in order. The first directory that loads wins.
    ///
    /// 1. `$IOS_EMULATOR_RUNNER`: an unpacked release directory (the one that holds `manifest.json`).
    /// 2. `<data directory>/Runner`: the unpacked release, or a directory of them (the newest version wins).
    /// 3. `<app bundle>/Contents/Resources/Runner`: where the shipped app carries it.
    /// 4. In a checkout of this repository: `runner/build/stage/devicelab-ios-runner-*-iphonesimulator`, which
    ///    `runner/scripts/build-release.sh` leaves behind.
    public static func candidateDirectories(
        environment: [String: String], paths: EmulatorPaths, resources: URL?, checkout: URL?
    ) -> [URL] {
        var roots: [URL] = []
        if let explicit = environment["IOS_EMULATOR_RUNNER"], !explicit.isEmpty {
            roots.append(URL(fileURLWithPath: explicit, isDirectory: true))
        }
        roots.append(paths.runnerDirectory)
        if let resources { roots.append(resources.appendingPathComponent("Runner", isDirectory: true)) }
        if let checkout {
            roots.append(checkout.appendingPathComponent("runner/build/stage", isDirectory: true))
        }
        var out: [URL] = []
        for root in roots {
            out.append(root)
            let children = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            let versions = children.filter { $0.hasPrefix("devicelab-ios-runner-") || $0.first?.isNumber == true }
            for name in versions.sorted(by: newestFirst) {
                out.append(root.appendingPathComponent(name, isDirectory: true))
            }
        }
        return out
    }

    private static func versionKey(_ name: String) -> [Int] {
        SimctlParser.versionKey(name.replacingOccurrences(of: "devicelab-ios-runner-", with: ""))
    }

    private static func newestFirst(_ a: String, _ b: String) -> Bool {
        let (x, y) = (versionKey(a), versionKey(b))
        return x == y ? a < b : y.lexicographicallyPrecedes(x)
    }

    /// The running app bundle's `Contents/Resources`. The headless `ios-emulator` lives in the bundle's
    /// `Contents/MacOS` (where DeviceLab looks for it), and a bare executable may not get a main bundle from
    /// Foundation, so the directory is also found from the executable's own path.
    public static func bundleResources(
        mainBundleResources: URL? = Bundle.main.resourceURL, executable: URL? = Bundle.main.executableURL
    ) -> URL? {
        if let mainBundleResources { return mainBundleResources }
        guard let executable else { return nil }
        let macOS = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
            contents.deletingLastPathComponent().pathExtension == "app"
        else { return nil }
        return contents.appendingPathComponent("Resources", isDirectory: true)
    }

    public static func locate(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        paths: EmulatorPaths = .current(),
        resources: URL? = Bundle.main.resourceURL,
        checkout: URL? = nil
    ) throws -> RunnerArtifact {
        let candidates = candidateDirectories(environment: environment, paths: paths, resources: resources, checkout: checkout)
        var invalid: [String] = []
        for directory in candidates {
            guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("manifest.json").path) else { continue }
            do { return try load(directory: directory) } catch {
                invalid.append("\(directory.path): \(error)")
            }
        }
        if let first = invalid.first { throw RunnerArtifactError.invalid(first) }
        throw RunnerArtifactError.notFound(candidates.map(\.path))
    }
}
