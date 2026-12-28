import Foundation

/// What a backend can make: the models and the installed iOS runtimes.
public struct BackendCatalog: Codable, Equatable, Sendable {
    public var models: [DeviceModel]
    public var runtimes: [Runtime]

    public init(models: [DeviceModel], runtimes: [Runtime]) {
        self.models = models
        self.runtimes = runtimes
    }
}

public enum BackendError: Error, Equatable, CustomStringConvertible {
    case unknownSimulator(String)
    case unavailable(String)
    /// The version guard for the private CoreSimulator API (`XcodeSupport`).
    case unsupportedXcode(String)
    case failed(String)

    public var description: String {
        switch self {
        case .unknownSimulator(let udid): return "no simulator \(udid)"
        case .unavailable(let why): return "the simulator backend is unavailable: \(why)"
        case .unsupportedXcode(let why): return "unsupported Xcode version: \(why)"
        case .failed(let why): return why
        }
    }
}

/// The one seam between the core and Apple's iOS Simulator. Every simulator lives in the emulator's private device
/// set, boots headless and never opens Simulator.app (ADR-0030).
///
/// `RealSimulatorBackend` is the real one (`xcrun simctl` for devices and apps, the `CoreSimulatorBridge` module for
/// frames and input). `StubSimulatorBackend` boots nothing. `guest_connect` (IOS-E3) bridges to `runnerEndpoint`.
public protocol SimulatorBackend: Sendable {
    /// The models and runtimes this Mac can make simulators from.
    func catalog() async throws -> BackendCatalog
    /// Creates a simulator for the spec and returns its UDID.
    func create(name: String, spec: DeviceSpec) async throws -> String
    /// Boots the simulator headless, waits for the boot to finish, and starts the UI runner when the backend has one.
    /// Booting a simulator that is already booted is not an error.
    ///
    /// `guestToken` is the device's guest token (`devicelab-emu/1`, "The guest token"): DeviceLab chose it, and the
    /// backend provisions it into the UI runner's launch environment, so DeviceLab authenticates to the runner with it.
    /// Without one the backend makes its own.
    func boot(udid: String, guestToken: String?) async throws
    func shutdown(udid: String) async throws
    /// Erases the simulator's contents and settings.
    func erase(udid: String) async throws
    func delete(udid: String) async throws
    /// Renames the simulator (the name `simctl list` shows). Works while it is booted.
    func rename(udid: String, name: String) async throws
    /// Copies a shut-down simulator, its apps and data included, under a new name and returns the copy's UDID.
    /// The copy is in the same device set and shut down. Cloning a booted simulator fails.
    func clone(udid: String, name: String) async throws -> String

    /// One look at how far the device has got (see `Readiness`). Does not wait.
    func readiness(udid: String) async throws -> Readiness
    /// Installs a simulator `.app` bundle.
    func install(app: URL, udid: String) async throws
    func launch(bundleID: String, udid: String) async throws
    func terminate(bundleID: String, udid: String) async throws

    /// The current screen.
    func frame(udid: String, request: FrameRequest) async throws -> Frame
    func touch(udid: String, phase: TouchPhase, x: Double, y: Double) async throws
    func key(udid: String, usage: UInt32, down: Bool) async throws
    func button(udid: String, button: HardwareButton, down: Bool) async throws
    /// Puts text on the simulator's pasteboard, for what the HID keyboard cannot type (characters outside the US layout).
    func pasteboard(udid: String, text: String) async throws

    /// The simulator's pasteboard text, or nil when it holds none.
    func pasteboardText(udid: String) async throws -> String?

    // MARK: Extended controls (IOS-E5)

    func setLocation(udid: String, _ point: Coordinate) async throws
    /// Moves the device along the route at its speed, then leaves it at the last point.
    func playRoute(udid: String, _ route: Route) async throws
    /// Stops a route and removes the simulated location.
    func clearLocation(udid: String) async throws
    func setAppearance(udid: String, _ appearance: Appearance) async throws
    func setIncreasedContrast(udid: String, _ enabled: Bool) async throws
    /// Overrides the given status bar fields; fields not given keep an earlier override.
    func overrideStatusBar(udid: String, _ override: StatusBarOverride) async throws
    func clearStatusBar(udid: String) async throws
    /// Delivers a push as if from APNs. Fails when the app is not installed.
    func pushNotification(udid: String, bundleID: String, payload: Data) async throws
    /// Grants, revokes or resets a privacy permission. Fails when the app is not installed.
    func setPermission(udid: String, bundleID: String, service: PrivacyService, action: PrivacyAction) async throws
    func biometric(udid: String, kind: BiometricKind, action: BiometricAction) async throws
    func openURL(udid: String, url: String) async throws
    /// A shake gesture (the device's motion event), the way Simulator.app's Shake Gesture does it.
    func shake(udid: String) async throws
    /// Turns the simulator. Throws `unavailable` (`DeviceGaps.orientation`) where the bridge cannot.
    func setOrientation(udid: String, _ orientation: PhoneOrientation) async throws
    /// More than one finger at once. Throws `unavailable` (`DeviceGaps.multiTouch`) where the bridge cannot.
    func multiTouch(udid: String, phase: TouchPhase, points: [PhonePoint]) async throws

    /// Where the device's UI runner listens, once it was started; nil without one.
    func runnerEndpoint(udid: String) async -> RunnerEndpoint?
}

extension SimulatorBackend {
    public func boot(udid: String) async throws {
        try await boot(udid: udid, guestToken: nil)
    }
}

/// An in-memory backend for tests, Linux and the window before IOS-E2. It boots nothing.
public actor StubSimulatorBackend: SimulatorBackend {
    public enum Call: Equatable, Sendable {
        case create(String)
        case boot(String)
        case shutdown(String)
        case erase(String)
        case delete(String)
        case rename(String, String)
        /// The source UDID and the copy's UDID.
        case clone(String, String)
        case install(String)
        case launch(String)
        case terminate(String)
        case touch(TouchPhase, Double, Double)
        case key(UInt32, Bool)
        case button(HardwareButton, Bool)
        case pasteboard(String)
        case setLocation(Coordinate)
        case playRoute(Route)
        case clearLocation
        case setAppearance(Appearance)
        case setIncreasedContrast(Bool)
        case overrideStatusBar(StatusBarOverride)
        case clearStatusBar
        case pushNotification(bundleID: String, payload: Data)
        case setPermission(bundleID: String, service: PrivacyService, action: PrivacyAction)
        case biometric(BiometricKind, BiometricAction)
        case openURL(String)
        case shake
        case setOrientation(PhoneOrientation)
        case multiTouch(TouchPhase, [PhonePoint])
    }

    public static let defaultCatalog = BackendCatalog(
        models: [
            DeviceModel(identifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16", name: "iPhone 16", family: .phone),
            DeviceModel(identifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max", name: "iPhone 16 Pro Max", family: .phone),
            DeviceModel(identifier: "com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M2", name: "iPad Air 11-inch (M2)", family: .pad),
        ],
        runtimes: [Runtime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-18-4", version: "18.4")]
    )

    public private(set) var calls: [Call] = []
    public private(set) var booted: Set<String> = []
    private var pasteboards: [String: String] = [:]
    /// Convenience for tests with one simulator. With multiple devices use pasteboardText(udid:).
    public var pasteboardContents: String? {
        guard simulators.count == 1, let udid = simulators.first else { return nil }
        return pasteboards[udid]
    }
    private var simulators: Set<String> = []
    private let stubCatalog: BackendCatalog
    /// When set, the next call fails with this error (and the setting clears).
    private var nextFailure: BackendError?
    private var counter = 0

    public init(catalog: BackendCatalog = StubSimulatorBackend.defaultCatalog) {
        self.stubCatalog = catalog
    }

    public func failNext(with error: BackendError) { nextFailure = error }

    public func catalog() async throws -> BackendCatalog {
        try takeFailure()
        return stubCatalog
    }

    public func create(name: String, spec: DeviceSpec) async throws -> String {
        try takeFailure()
        counter += 1
        let udid = String(format: "00000000-0000-0000-0000-%012d", counter)
        simulators.insert(udid)
        calls.append(.create(udid))
        return udid
    }

    public func boot(udid: String, guestToken: String?) async throws {
        try check(udid)
        booted.insert(udid)
        calls.append(.boot(udid))
    }

    public func shutdown(udid: String) async throws {
        try check(udid)
        booted.remove(udid)
        calls.append(.shutdown(udid))
    }

    public func erase(udid: String) async throws {
        try check(udid)
        pasteboards[udid] = nil
        calls.append(.erase(udid))
    }

    public func delete(udid: String) async throws {
        try check(udid)
        pasteboards[udid] = nil
        simulators.remove(udid)
        booted.remove(udid)
        calls.append(.delete(udid))
    }

    public func rename(udid: String, name: String) async throws {
        try check(udid)
        calls.append(.rename(udid, name))
    }

    public func clone(udid: String, name: String) async throws -> String {
        try check(udid)
        guard !booted.contains(udid) else {
            throw BackendError.failed("simctl clone failed: Unable to clone device in current state: Booted")
        }
        counter += 1
        let copy = String(format: "00000000-0000-0000-0000-%012d", counter)
        simulators.insert(copy)
        calls.append(.clone(udid, copy))
        return copy
    }

    public func readiness(udid: String) async throws -> Readiness {
        try check(udid)
        return Readiness(stage: booted.contains(udid) ? .springBoard : .notBooted)
    }

    public func install(app: URL, udid: String) async throws {
        try check(udid)
        calls.append(.install(app.lastPathComponent))
    }

    public func launch(bundleID: String, udid: String) async throws {
        try check(udid)
        calls.append(.launch(bundleID))
    }

    public func terminate(bundleID: String, udid: String) async throws {
        try check(udid)
        calls.append(.terminate(bundleID))
    }

    /// A 1×1 JPEG-shaped payload: the stub has no screen.
    public func frame(udid: String, request: FrameRequest) async throws -> Frame {
        try check(udid)
        return Frame(data: Data([0xFF, 0xD8, 0xFF, 0xD9]), format: request.format, width: 1, height: 1)
    }

    public func touch(udid: String, phase: TouchPhase, x: Double, y: Double) async throws {
        try check(udid)
        calls.append(.touch(phase, x, y))
    }

    public func key(udid: String, usage: UInt32, down: Bool) async throws {
        try check(udid)
        calls.append(.key(usage, down))
    }

    public func button(udid: String, button: HardwareButton, down: Bool) async throws {
        try check(udid)
        calls.append(.button(button, down))
    }

    public func pasteboard(udid: String, text: String) async throws {
        try check(udid)
        pasteboards[udid] = text
        calls.append(.pasteboard(text))
    }

    public func pasteboardText(udid: String) async throws -> String? {
        try check(udid)
        return pasteboards[udid]
    }

    public func setLocation(udid: String, _ point: Coordinate) async throws {
        try check(udid)
        calls.append(.setLocation(point))
    }

    public func playRoute(udid: String, _ route: Route) async throws {
        try check(udid)
        calls.append(.playRoute(route))
    }

    public func clearLocation(udid: String) async throws {
        try check(udid)
        calls.append(.clearLocation)
    }

    public func setAppearance(udid: String, _ appearance: Appearance) async throws {
        try check(udid)
        calls.append(.setAppearance(appearance))
    }

    public func setIncreasedContrast(udid: String, _ enabled: Bool) async throws {
        try check(udid)
        calls.append(.setIncreasedContrast(enabled))
    }

    public func overrideStatusBar(udid: String, _ override: StatusBarOverride) async throws {
        try check(udid)
        calls.append(.overrideStatusBar(override))
    }

    public func clearStatusBar(udid: String) async throws {
        try check(udid)
        calls.append(.clearStatusBar)
    }

    public func pushNotification(udid: String, bundleID: String, payload: Data) async throws {
        try check(udid)
        calls.append(.pushNotification(bundleID: bundleID, payload: payload))
    }

    public func setPermission(udid: String, bundleID: String, service: PrivacyService, action: PrivacyAction) async throws {
        try check(udid)
        calls.append(.setPermission(bundleID: bundleID, service: service, action: action))
    }

    public func biometric(udid: String, kind: BiometricKind, action: BiometricAction) async throws {
        try check(udid)
        calls.append(.biometric(kind, action))
    }

    public func openURL(udid: String, url: String) async throws {
        try check(udid)
        calls.append(.openURL(url))
    }

    public func shake(udid: String) async throws {
        try check(udid)
        calls.append(.shake)
    }

    public func setOrientation(udid: String, _ orientation: PhoneOrientation) async throws {
        try check(udid)
        calls.append(.setOrientation(orientation))
    }

    public func multiTouch(udid: String, phase: TouchPhase, points: [PhonePoint]) async throws {
        try check(udid)
        calls.append(.multiTouch(phase, points))
    }

    public func runnerEndpoint(udid: String) async -> RunnerEndpoint? { nil }

    private func check(_ udid: String) throws {
        try takeFailure()
        guard simulators.contains(udid) else { throw BackendError.unknownSimulator(udid) }
    }

    private func takeFailure() throws {
        if let failure = nextFailure {
            nextFailure = nil
            throw failure
        }
    }
}
