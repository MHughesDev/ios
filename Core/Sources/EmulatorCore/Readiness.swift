import Foundation

/// How far a booting device has got. A device is `running` only when it is ready.
///
/// | stage          | what is up                                              |
/// | -------------- | ------------------------------------------------------- |
/// | `notBooted`    | the simulator is shut down or still booting             |
/// | `booted`       | the simulator booted; SpringBoard is not up yet         |
/// | `springBoard`  | SpringBoard is up: the screen and input are usable      |
/// | `runner`       | the UI runner answers `hello` over loopback HTTP        |
///
/// Lifecycle mapping (`DeviceManager.start`): the device is `starting` while the stage is below what is required; it
/// becomes `running` once it is ready; it goes to `error` if SpringBoard does not come up in time; and when
/// SpringBoard is up but the required runner does not answer in time it is `running` and then `quarantined`, because it
/// failed its health check (DeviceLab's meaning of `quarantined`).
public struct Readiness: Equatable, Sendable {
    public enum Stage: Int, Comparable, Sendable, CaseIterable {
        case notBooted
        case booted
        case springBoard
        case runner

        public static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var stage: Stage
    /// Whether this backend starts a UI runner for the device. Without one, SpringBoard is the last stage.
    public var runnerRequired: Bool
    /// Why the next stage is not up yet, when the backend knows (for example that the runner process exited).
    public var detail: String?

    /// An exited test session cannot become ready by waiting longer.
    public var runnerExited: Bool

    public init(stage: Stage, runnerRequired: Bool = false, detail: String? = nil, runnerExited: Bool = false) {
        self.stage = stage
        self.runnerRequired = runnerRequired
        self.detail = detail
        self.runnerExited = runnerExited
    }

    /// The screen and input work.
    public var isUsable: Bool { stage >= .springBoard }
    public var isReady: Bool { stage >= (runnerRequired ? .runner : .springBoard) }

    public var summary: String {
        switch stage {
        case .notBooted: return "the simulator has not booted"
        case .booted: return "the simulator booted but SpringBoard is not up"
        case .springBoard: return runnerRequired ? "SpringBoard is up but the UI runner does not answer" : "ready"
        case .runner: return "ready"
        }
    }
}

/// How long `DeviceManager` waits for a device to become ready.
public struct ReadinessPolicy: Equatable, Sendable {
    public var timeout: TimeInterval
    public var pollInterval: TimeInterval

    public init(timeout: TimeInterval = 120, pollInterval: TimeInterval = 1) {
        self.timeout = timeout
        self.pollInterval = pollInterval
    }

    public static let `default` = ReadinessPolicy()
}

/// Where the UI runner of one device listens: loopback HTTP, with a per-device token (`devicelab-guest/1`).
/// `guest_connect` (IOS-E3) hands this to DeviceLab.
public struct RunnerEndpoint: Equatable, Sendable {
    public var port: Int
    public var token: String

    public init(port: Int, token: String) {
        self.port = port
        self.token = token
    }
}
