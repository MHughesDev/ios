import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Asks whether a runner answers `hello`. A protocol so tests need no network.
public protocol RunnerProbe: Sendable {
    func isAnswering(_ endpoint: RunnerEndpoint) async -> Bool
}

/// `POST http://127.0.0.1:<port>/rpc` with the bearer token and a `hello` request (`devicelab-guest/1` over loopback
/// HTTP). Answering means an HTTP 200 whose body has a `result`.
public struct HTTPRunnerProbe: RunnerProbe {
    public init() {}

    public func isAnswering(_ endpoint: RunnerEndpoint) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(endpoint.port)/rpc") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "id": 1, "method": "hello",
            "params": ["protocol": RunnerArtifact.protocolName, "token": endpoint.token],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        return await withCheckedContinuation { continuation in
            session.dataTask(with: request) { data, response, _ in
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data,
                    let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    object["result"] != nil
                else { return continuation.resume(returning: false) }
                continuation.resume(returning: true)
            }.resume()
        }
    }
}

/// How to start the UI runner in a booted simulator:
///
///     xcrun xcodebuild test-without-building -xctestrun <private copy> -destination id=<udid>
///         -only-testing:RunnerUITests/DeviceLabRunnerTests/testServe
///
/// The token and port go into a private copy of the `.xctestrun` (mode 0600, under the test target's
/// `EnvironmentVariables`), so the token is not in `xcodebuild`'s own environment or command line.
public struct RunnerLauncher: Sendable {
    public let artifact: RunnerArtifact
    public let runDirectory: URL

    public init(artifact: RunnerArtifact, runDirectory: URL) {
        self.artifact = artifact
        self.runDirectory = runDirectory
    }

    public func xcodebuildArguments(xctestrun: URL, udid: String) -> [String] {
        [
            "xcodebuild", "test-without-building", "-xctestrun", xctestrun.path, "-destination", "id=\(udid)",
            "-only-testing:\(artifact.manifest.test)",
        ]
    }

    /// Writes the private `.xctestrun` for one device and returns it.
    public func writePrivateXCTestRun(udid: String, endpoint: RunnerEndpoint) throws -> URL {
        let source = try Data(contentsOf: artifact.xctestrun)
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var plist = try PropertyListSerialization.propertyList(from: source, options: [], format: &format)
            as? [String: Any]
        else { throw RunnerArtifactError.invalid(".xctestrun is not a property list dictionary") }
        let environment = [
            "DEVICELAB_RUNNER_TOKEN": endpoint.token,
            "DEVICELAB_RUNNER_PORT": String(endpoint.port),
        ]
        plist = Self.rewrite(plist, testRoot: artifact.directory.path, environment: environment)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(
            at: runDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = runDirectory.appendingPathComponent("\(udid.lowercased()).xctestrun")
        try? FileManager.default.removeItem(at: file)
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw BackendError.failed("cannot write \(file.path)") }
        return file
    }

    /// Replaces `__TESTROOT__` (the archive's directory, in the original) with its path, and sets the environment of
    /// every test target. Handles `.xctestrun` format 1 (a target per top-level key) and 2 (`TestConfigurations`).
    static func rewrite(_ plist: [String: Any], testRoot: String, environment: [String: String]) -> [String: Any] {
        func replacing(_ value: Any) -> Any {
            if let text = value as? String { return text.replacingOccurrences(of: "__TESTROOT__", with: testRoot) }
            if let array = value as? [Any] { return array.map(replacing) }
            if let dictionary = value as? [String: Any] { return dictionary.mapValues(replacing) }
            return value
        }
        func withEnvironment(_ target: [String: Any]) -> [String: Any] {
            var target = target
            var merged = (target["EnvironmentVariables"] as? [String: Any]) ?? [:]
            for (key, value) in environment { merged[key] = value }
            target["EnvironmentVariables"] = merged
            return target
        }
        guard let all = replacing(plist) as? [String: Any] else { return plist }
        var out = all
        if var configurations = all["TestConfigurations"] as? [[String: Any]] {
            for index in configurations.indices {
                if let targets = configurations[index]["TestTargets"] as? [[String: Any]] {
                    configurations[index]["TestTargets"] = targets.map(withEnvironment)
                }
            }
            out["TestConfigurations"] = configurations
        } else {
            for (key, value) in all where key != "__xctestrun_metadata__" {
                if let target = value as? [String: Any] { out[key] = withEnvironment(target) }
            }
        }
        return out
    }
}

public enum LoopbackPort {
    /// A free TCP port on 127.0.0.1 in 1024...65535 (the runner refuses ports below 1024).
    public static func free() throws -> Int {
        #if canImport(Darwin)
        let streamType = SOCK_STREAM
        #else
        let streamType = Int32(SOCK_STREAM.rawValue)
        #endif
        let fd = socket(AF_INET, streamType, 0)
        guard fd >= 0 else { throw BackendError.failed("cannot open a socket to find a free port") }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { throw BackendError.failed("cannot find a free loopback port") }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else { throw BackendError.failed("cannot read the loopback port") }
        let port = Int(UInt16(bigEndian: address.sin_port))
        guard port >= 1024 else { throw BackendError.failed("the system gave port \(port), below 1024") }
        return port
    }
}

public enum RunnerToken {
    /// 192 random bits, URL-safe (the runner wants at least 128 and 22 characters).
    public static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<24).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
