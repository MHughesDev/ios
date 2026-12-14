#if os(macOS)
import EmulatorCore
import Foundation

/// One simulator's screen and input. Features open lazily, so a change in one private API (say the HID client) never
/// takes the screen down with it.
final class CoreSimulatorSession: SimulatorIOSession, @unchecked Sendable {
    private let setPath: String
    private let udid: String
    private let lock = NSLock()
    private var target: SimTarget?
    private var framebuffer: Framebuffer?
    private var hid: HID?

    init(setPath: String, udid: String) {
        self.setPath = setPath
        self.udid = udid
    }

    private func resolveTarget() throws -> SimTarget {
        lock.lock()
        defer { lock.unlock() }
        if let target { return target }
        let made = try SimTarget(setPath: setPath, udid: udid)
        target = made
        return made
    }

    private func screen() throws -> Framebuffer {
        let t = try resolveTarget()
        lock.lock()
        defer { lock.unlock() }
        if let framebuffer { return framebuffer }
        let made = Framebuffer(target: t)
        framebuffer = made
        return made
    }

    private func input() throws -> HID {
        let t = try resolveTarget()
        lock.lock()
        defer { lock.unlock() }
        if let hid { return hid }
        let made = try HID(target: t)
        hid = made
        return made
    }

    func frame(_ request: FrameRequest) throws -> Frame {
        try screen().capture(request)
    }

    func touch(phase: TouchPhase, x: Double, y: Double) throws {
        try input().touch(x: x, y: y, down: phase != .up)
    }

    func key(usage: UInt32, down: Bool) throws {
        try input().key(usage: usage, down: down)
    }

    func button(_ button: HardwareButton, down: Bool) throws {
        try input().press(button, down: down)
    }
}

public struct CoreSimulatorIOProvider: SimulatorIOProvider {
    public init() {}

    /// The version guard runs first: on an unsupported Xcode no private framework is loaded.
    public func openSession(deviceSet: URL, udid: String, xcode: XcodeVersion?) throws -> any SimulatorIOSession {
        try XcodeSupport.check(xcode)
        PrivateAPI.load()
        guard PrivateAPI.coreSimulator != nil else {
            throw BackendError.unavailable(
                "CoreSimulator could not be loaded: \(PrivateAPI.loadErrors.joined(separator: "; "))")
        }
        let session = CoreSimulatorSession(setPath: deviceSet.path, udid: udid)
        // Resolve the device now so a wrong set or UDID fails here, not at the first frame.
        _ = try SimTarget(setPath: deviceSet.path, udid: udid)
        return session
    }

    /// Which private pieces this Xcode has, without a device: for the test that loads them on a CI runner.
    public static func probeFrameworks(xcode: XcodeVersion?) throws -> [String: Bool] {
        try XcodeSupport.check(xcode)
        PrivateAPI.load()
        return [
            "core_simulator": PrivateAPI.coreSimulator != nil,
            "simulator_kit": PrivateAPI.simulatorKit != nil,
            "sim_service_context": NSClassFromString("SimServiceContext") != nil,
            "hid_client": (NSClassFromString("SimulatorKit.SimDeviceLegacyHIDClient")
                ?? NSClassFromString("SimDeviceLegacyHIDClient")) != nil,
            "indigo_mouse": PrivateAPI.symbol("IndigoHIDMessageForMouseNSEvent") != nil,
            "indigo_keyboard": PrivateAPI.symbol("IndigoHIDMessageForKeyboardArbitrary") != nil,
            "indigo_button": PrivateAPI.symbol("IndigoHIDMessageForButton") != nil,
        ]
    }
}
#endif
