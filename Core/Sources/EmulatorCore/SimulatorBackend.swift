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
    case failed(String)

    public var description: String {
        switch self {
        case .unknownSimulator(let udid): return "no simulator \(udid)"
        case .unavailable(let why): return "the simulator backend is unavailable: \(why)"
        case .failed(let why): return why
        }
    }
}

/// The one seam between the core and Apple's iOS Simulator. Every simulator lives in the emulator's private device
/// set, boots headless and never opens Simulator.app (ADR-0030).
///
/// The real backend (CoreSimulator through `simctl` and the private framework) is IOS-E2 and macOS only.
/// Frame capture, input, app install and the runner bridge join this protocol with IOS-E2 and IOS-E3.
public protocol SimulatorBackend: Sendable {
    /// The models and runtimes this Mac can make simulators from.
    func catalog() async throws -> BackendCatalog
    /// Creates a simulator for the spec and returns its UDID.
    func create(name: String, spec: DeviceSpec) async throws -> String
    /// Boots the simulator headless.
    func boot(udid: String) async throws
    func shutdown(udid: String) async throws
    /// Erases the simulator's contents and settings.
    func erase(udid: String) async throws
    func delete(udid: String) async throws
}

/// An in-memory backend for tests, Linux and the window before IOS-E2. It boots nothing.
public actor StubSimulatorBackend: SimulatorBackend {
    public enum Call: Equatable, Sendable {
        case create(String)
        case boot(String)
        case shutdown(String)
        case erase(String)
        case delete(String)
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

    public func boot(udid: String) async throws {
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
        calls.append(.erase(udid))
    }

    public func delete(udid: String) async throws {
        try check(udid)
        simulators.remove(udid)
        booted.remove(udid)
        calls.append(.delete(udid))
    }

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
