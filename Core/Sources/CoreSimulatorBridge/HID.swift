#if os(macOS)
import CoreGraphics
import Darwin
import EmulatorCore
import Foundation

private final class ErrorBox: @unchecked Sendable {
    var error: NSError?
}

/// Input: SimulatorKit's `SimDeviceLegacyHIDClient` sending Indigo HID messages (touch, keyboard, hardware buttons).
final class HID: @unchecked Sendable {
    typealias MouseFn = @convention(c) (
        UnsafeMutablePointer<CGPoint>?, UnsafeMutablePointer<CGPoint>?, UInt32, UInt, CGSize, UInt32
    ) -> UnsafeMutableRawPointer?
    typealias KeyboardFn = @convention(c) (UInt32, UInt32) -> UnsafeMutableRawPointer?
    typealias ButtonFn = @convention(c) (UInt32, UInt32, UInt32) -> UnsafeMutableRawPointer?
    typealias HIDArbitraryFn = @convention(c) (UInt32, UInt32, UInt32, UInt32) -> UnsafeMutableRawPointer?
    typealias Completion = @convention(block) (NSError?) -> Void
    typealias SendFn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer, ObjCBool, AnyObject, Completion) -> Void

    // Indigo layout (bytes; pack(4)): message = mach_msg_header_t (0x18) + innerSize u32 @0x18 + eventType u8 @0x1c
    // + payloads @0x20. Payload: field1 u32 @0, timestamp u64 @4, field3 u32 @12, event @16.
    // IndigoTouch event: field1 u32 @0, field2 u32 @4, field3 u32 @8, xRatio f64 @12, yRatio f64 @20, ...
    static let payloadOffset = 0x20
    static let eventOffset = 16
    static let eventTypeTouch: UInt8 = 2
    static let targetHardware: UInt32 = 0x33
    static let targetTouchScreen: UInt32 = 0x32
    static let buttonSources: [HardwareButton: UInt32] = [
        .home: 0x0, .lock: 0x1, .side: 0xBB8, .siri: 0x400002, .applePay: 0x1F4,
    ]
    // Consumer page (0x0C) usages for the experimental volume path.
    static let consumerUsages: [HardwareButton: UInt32] = [.volumeUp: 0xE9, .volumeDown: 0xEA]

    private let client: AnyObject
    private let queue = DispatchQueue(label: "ios-emulator.hid")
    private let lock = NSLock()
    private let mouse: MouseFn?
    private let keyboard: KeyboardFn?
    private let button: ButtonFn?
    private let hidArbitrary: HIDArbitraryFn?

    init(target: SimTarget) throws {
        guard PrivateAPI.simulatorKit != nil else {
            throw BackendError.unavailable(
                "SimulatorKit could not be loaded: \(PrivateAPI.loadErrors.joined(separator: "; "))")
        }
        guard let cls: AnyClass = NSClassFromString("SimulatorKit.SimDeviceLegacyHIDClient")
            ?? NSClassFromString("SimDeviceLegacyHIDClient")
        else {
            throw PrivateAPI.missing("the SimDeviceLegacyHIDClient class")
        }
        // [[SimDeviceLegacyHIDClient alloc] initWithDevice:error:]. Reference counts are deliberately leaked
        // (Unmanaged + takeUnretainedValue): one client lives for the whole session, and leaking is safe.
        typealias AllocFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        typealias InitFn = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutableRawPointer?) -> Unmanaged<AnyObject>?
        guard let alloc = ObjC.method(cls as AnyObject, "alloc"),
              let raw = unsafeBitCast(alloc.0, to: AllocFn.self)(cls as AnyObject, alloc.1)?.takeUnretainedValue(),
              let initializer = ObjC.method(raw, "initWithDevice:error:"),
              let made = unsafeBitCast(initializer.0, to: InitFn.self)(raw, initializer.1, target.device, nil)?
              .takeUnretainedValue()
        else {
            throw BackendError.unavailable("could not create the simulator HID client")
        }
        client = made
        mouse = PrivateAPI.symbol("IndigoHIDMessageForMouseNSEvent").map { unsafeBitCast($0, to: MouseFn.self) }
        keyboard = PrivateAPI.symbol("IndigoHIDMessageForKeyboardArbitrary").map {
            unsafeBitCast($0, to: KeyboardFn.self)
        }
        button = PrivateAPI.symbol("IndigoHIDMessageForButton").map { unsafeBitCast($0, to: ButtonFn.self) }
        hidArbitrary = PrivateAPI.symbol("IndigoHIDMessageForHIDArbitrary").map {
            unsafeBitCast($0, to: HIDArbitraryFn.self)
        }
        if mouse == nil && keyboard == nil && button == nil {
            throw PrivateAPI.missing("SimulatorKit's Indigo HID message functions")
        }
    }

    /// Hand a malloc'd Indigo message to the HID client, which frees it (freeWhenDone).
    private func send(_ message: UnsafeMutableRawPointer) throws {
        guard let m = ObjC.method(client, "sendWithMessage:freeWhenDone:completionQueue:completion:") else {
            free(message)
            throw PrivateAPI.missing("SimDeviceLegacyHIDClient.sendWithMessage:freeWhenDone:completionQueue:completion:")
        }
        let done = DispatchSemaphore(value: 0)
        let box = ErrorBox()
        let completion: Completion = { error in
            box.error = error
            done.signal()
        }
        lock.lock()
        defer { lock.unlock() }
        unsafeBitCast(m.0, to: SendFn.self)(client, m.1, message, ObjCBool(true), queue, completion)
        if done.wait(timeout: .now() + 5) == .timedOut {
            throw BackendError.failed("the simulator did not acknowledge the input event")
        }
        if let error = box.error {
            throw BackendError.failed("the simulator rejected the input event: \(error.localizedDescription)")
        }
    }

    func touch(x: Double, y: Double, down: Bool) throws {
        guard let mouse else {
            throw PrivateAPI.missing("IndigoHIDMessageForMouseNSEvent")
        }
        var point = CGPoint(x: x, y: y)
        // NSEventTypeLeftMouseDown = 1, NSEventTypeLeftMouseUp = 2. Older SimulatorKit builds take a 5th BOOL
        // argument instead of (NSSize, edge); passing a zero edge and a size is ABI-compatible with both.
        guard let base = mouse(&point, nil, HID.targetTouchScreen, down ? 1 : 2, CGSize(width: 1, height: 1), 0) else {
            throw BackendError.unavailable("could not build a touch message")
        }
        defer { free(base) }
        let allocated = malloc_size(base)
        let po = HID.payloadOffset
        var payloadSize = Int(base.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) - po  // msgh_size
        if payloadSize < 64 || payloadSize > 1024 {
            payloadSize = Int(base.loadUnaligned(fromByteOffset: 0x18, as: UInt32.self))  // innerSize
        }
        if payloadSize < 64 || payloadSize > 1024 {
            payloadSize = allocated - po
        }
        guard payloadSize >= 64, po + payloadSize <= allocated else {
            throw BackendError.unavailable("unexpected Indigo message layout (\(allocated) bytes)")
        }
        // idb's construction: one message carrying two copies of the touch payload, the second marked as such.
        let size = po + 2 * payloadSize
        guard let message = calloc(1, size) else {
            throw BackendError.failed("out of memory")
        }
        message.storeBytes(of: UInt32(size), toByteOffset: 4, as: UInt32.self)
        message.storeBytes(of: UInt32(payloadSize), toByteOffset: 0x18, as: UInt32.self)
        message.storeBytes(of: HID.eventTypeTouch, toByteOffset: 0x1C, as: UInt8.self)
        let first = message + po
        first.storeBytes(of: UInt32(0x0B), toByteOffset: 0, as: UInt32.self)
        first.storeBytes(of: mach_absolute_time(), toByteOffset: 4, as: UInt64.self)
        let eventLength = payloadSize - HID.eventOffset
        memcpy(first + HID.eventOffset, base + po + HID.eventOffset, eventLength)
        let event = first + HID.eventOffset
        if !HID.containsRatio(event, eventLength, x, y) && (x != 0 || y != 0) {
            event.storeBytes(of: x, toByteOffset: 12, as: Double.self)
            event.storeBytes(of: y, toByteOffset: 20, as: Double.self)
        }
        let second = first + payloadSize
        memcpy(second, first, payloadSize)
        (second + HID.eventOffset).storeBytes(of: UInt32(1), toByteOffset: 0, as: UInt32.self)
        (second + HID.eventOffset).storeBytes(of: UInt32(2), toByteOffset: 4, as: UInt32.self)
        try send(message)
    }

    /// Whether Indigo already stored (x, y) as consecutive doubles in the event (then its layout wins over ours).
    private static func containsRatio(_ event: UnsafeMutableRawPointer, _ length: Int, _ x: Double, _ y: Double) -> Bool {
        if x == 0 && y == 0 {
            return false
        }
        var offset = 0
        while offset + 16 <= length {
            let a = event.loadUnaligned(fromByteOffset: offset, as: Double.self)
            let b = event.loadUnaligned(fromByteOffset: offset + 8, as: Double.self)
            if a == x && b == y {
                return true
            }
            offset += 4
        }
        return false
    }

    func key(usage: UInt32, down: Bool) throws {
        guard let keyboard else {
            throw PrivateAPI.missing("IndigoHIDMessageForKeyboardArbitrary")
        }
        guard let message = keyboard(usage, down ? 1 : 2) else {
            throw BackendError.unavailable("could not build a keyboard message")
        }
        try send(message)
    }

    func press(_ name: HardwareButton, down: Bool) throws {
        if let source = HID.buttonSources[name] {
            guard let button else {
                throw PrivateAPI.missing("IndigoHIDMessageForButton")
            }
            guard let message = button(source, down ? 1 : 2, HID.targetHardware) else {
                throw BackendError.unavailable("could not build a button message")
            }
            try send(message)
            return
        }
        if let usage = HID.consumerUsages[name] {
            // EXPERIMENTAL: volume keys as consumer-page HID usages; the signature is inferred, not documented.
            guard let hidArbitrary else {
                throw BackendError.unavailable("volume buttons are not supported by this Xcode")
            }
            guard let message = hidArbitrary(HID.targetHardware, 0x0C, usage, down ? 1 : 2) else {
                throw BackendError.unavailable("could not build a volume button message")
            }
            try send(message)
            return
        }
        throw BackendError.failed("unknown button \(name.rawValue)")
    }
}
#endif
