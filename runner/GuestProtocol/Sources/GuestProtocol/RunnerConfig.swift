import Foundation

/// The runner's launch settings, from the environment DeviceLab gives the XCUITest run.
///
/// - `DEVICELAB_RUNNER_TOKEN` (required): the per-device token: `hello`'s `token` and every request's
///   `Authorization: Bearer` header. At least 22 characters (DeviceLab issues at least 128 bits, URL-safe).
/// - `DEVICELAB_RUNNER_PORT` (required): the TCP port to listen on, on 127.0.0.1 only (1024...65535).
/// - `DEVICELAB_RUNNER_TIMEOUT_MS` (optional, default 30000): how long one request may take before it is answered
///   with `timeout` (1000...600000).
///
/// With `xcodebuild test-without-building`, DeviceLab sets them as `TEST_RUNNER_DEVICELAB_RUNNER_TOKEN` etc.
/// (xcodebuild strips the `TEST_RUNNER_` prefix and passes them to the test runner), or writes them into the
/// `.xctestrun` file's `EnvironmentVariables`. See runner/README.md.
public struct RunnerConfig: Equatable {
    public static let tokenKey = "DEVICELAB_RUNNER_TOKEN"
    public static let portKey = "DEVICELAB_RUNNER_PORT"
    public static let timeoutKey = "DEVICELAB_RUNNER_TIMEOUT_MS"
    public static let minTokenLength = 22  // 128 bits as URL-safe base64
    public static let defaultTimeoutMs = 30_000

    public let token: String
    public let port: UInt16
    public let timeoutMs: Int

    public init(token: String, port: UInt16, timeoutMs: Int = RunnerConfig.defaultTimeoutMs) {
        self.token = token
        self.port = port
        self.timeoutMs = timeoutMs
    }

    /// Reads the settings, or says plainly which one is missing or wrong.
    public static func from(environment env: [String: String]) -> Result<RunnerConfig, ConfigError> {
        guard let token = env[tokenKey], !token.isEmpty else {
            return .failure(ConfigError("\(tokenKey) is not set"))
        }
        guard token.count >= minTokenLength else {
            return .failure(ConfigError("\(tokenKey) must be at least \(minTokenLength) characters"))
        }
        guard let rawPort = env[portKey], let port = Int(rawPort), (1024...65535).contains(port) else {
            return .failure(ConfigError("\(portKey) must be a port number from 1024 to 65535"))
        }
        var timeout = defaultTimeoutMs
        if let raw = env[timeoutKey], !raw.isEmpty {
            guard let t = Int(raw), (1000...600_000).contains(t) else {
                return .failure(ConfigError("\(timeoutKey) must be from 1000 to 600000"))
            }
            timeout = t
        }
        return .success(RunnerConfig(token: token, port: UInt16(port), timeoutMs: timeout))
    }
}

public struct ConfigError: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}
