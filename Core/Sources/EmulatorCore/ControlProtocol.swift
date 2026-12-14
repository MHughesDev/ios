/// The host contract DeviceLab drives the headless emulator with: `devicelab-emu/1` (ADR-0030, decision 2).
///
/// It is being specified in DeviceLab now (plan item DL-E1, `docs/api/emulator-protocol.md`), so nothing here
/// implements it yet. Headless mode serves it from IOS-E3, against the conformance vectors DL-E1 publishes.
public enum EmulatorControlProtocol {
    public static let name = "devicelab-emu/1"
    /// Whether this build serves the protocol. False until IOS-E3.
    public static let implemented = false
}

public enum ControlServerError: Error, Equatable, CustomStringConvertible {
    case notImplemented

    public var description: String {
        "the \(EmulatorControlProtocol.name) control endpoint is not implemented yet (IOS-E3; the protocol is DeviceLab's DL-E1)"
    }
}

/// The named stub of headless mode's control endpoint. IOS-E3 replaces `serve()` with the loopback listener
/// (per-run token, JSON lines) over `DeviceManager`.
public struct EmulatorControlServer: Sendable {
    public let manager: DeviceManager

    public init(manager: DeviceManager) {
        self.manager = manager
    }

    public func serve() async throws {
        throw ControlServerError.notImplemented
    }
}
