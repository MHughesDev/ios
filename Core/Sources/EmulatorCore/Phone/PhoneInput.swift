import Foundation

/// Turns what the window sees (a point in the rotated screen, scroll deltas, key codes) into what `DeviceManager`
/// takes: 0...1 fractions of the portrait screen, and USB HID usages.
public enum TouchMapper {
    /// `point` is in the screen as drawn (its size `drawn`, already turned with `orientation`). The result is the
    /// fraction of the portrait screen, clamped to 0...1, because the simulator itself is always portrait: rotating the
    /// window rotates the picture only (IOS-E4; a real rotation is a backend gap).
    public static func fractions(point: PhonePoint, drawn: PhoneSize, orientation: PhoneOrientation) -> PhonePoint {
        guard drawn.width > 0, drawn.height > 0 else { return PhonePoint(x: 0, y: 0) }
        let u = clamp(point.x / drawn.width)
        let v = clamp(point.y / drawn.height)
        switch orientation.quarterTurns {
        case 1: return PhonePoint(x: v, y: 1 - u)  // turned clockwise
        case 2: return PhonePoint(x: 1 - u, y: 1 - v)
        case 3: return PhonePoint(x: 1 - v, y: u)  // turned counter-clockwise
        default: return PhonePoint(x: u, y: v)
        }
    }

    static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
}

/// Trackpad scrolling as a touch drag: a finger goes down at the pointer, follows the scroll and lifts when the
/// scroll ends. The caller feeds it scroll deltas in drawn points and sends each returned point as a move.
public struct ScrollDragSynthesizer: Equatable, Sendable {
    public private(set) var start: PhonePoint
    public private(set) var current: PhonePoint
    public let bounds: PhoneSize
    /// Natural scrolling: content follows the fingers, so the finger moves the way the deltas point.
    public var natural: Bool

    public init(start: PhonePoint, bounds: PhoneSize, natural: Bool = true) {
        self.start = start
        self.current = start
        self.bounds = bounds
        self.natural = natural
    }

    /// Adds a scroll delta (AppKit's `scrollingDeltaX/Y`: positive Y is content moving down) and returns the new
    /// finger position, held inside the screen.
    public mutating func scroll(dx: Double, dy: Double) -> PhonePoint {
        let sign = natural ? 1.0 : -1.0
        current = PhonePoint(
            x: min(max(current.x + dx * sign, 0), bounds.width),
            y: min(max(current.y + dy * sign, 0), bounds.height))
        return current
    }
}

/// Mac virtual key codes (`NSEvent.keyCode`, ANSI layout) to USB HID usages on page 7, which `DeviceManager.key` takes.
public enum HIDKeyMap {
    public static func usage(forMacKeyCode code: UInt16) -> UInt32? { table[code] }

    static let table: [UInt16: UInt32] = [
        // Letters.
        0: 0x04, 11: 0x05, 8: 0x06, 2: 0x07, 14: 0x08, 3: 0x09, 5: 0x0A, 4: 0x0B, 34: 0x0C, 38: 0x0D, 40: 0x0E,
        37: 0x0F, 46: 0x10, 45: 0x11, 31: 0x12, 35: 0x13, 12: 0x14, 15: 0x15, 1: 0x16, 17: 0x17, 32: 0x18, 9: 0x19,
        13: 0x1A, 7: 0x1B, 16: 0x1C, 6: 0x1D,
        // Digits, 1 to 9 then 0.
        18: 0x1E, 19: 0x1F, 20: 0x20, 21: 0x21, 23: 0x22, 22: 0x23, 26: 0x24, 28: 0x25, 25: 0x26, 29: 0x27,
        // Return, Escape, Delete (backspace), Tab, Space.
        36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C,
        // - = [ ] \ ; ' ` , . /
        27: 0x2D, 24: 0x2E, 33: 0x2F, 30: 0x30, 42: 0x31, 41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38,
        // F1 to F12.
        122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43,
        103: 0x44, 111: 0x45,
        // Home, Page Up, Forward Delete, End, Page Down, then Right, Left, Down, Up.
        115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E, 124: 0x4F, 123: 0x50, 125: 0x51, 126: 0x52,
    ]

    /// Modifier keys have their own usages and arrive as flag changes, not key downs: (flag mask bit, left usage).
    /// The mask bits are `NSEvent.ModifierFlags` raw values.
    public static let modifiers: [(mask: UInt, usage: UInt32)] = [
        (0x0002_0000, 0xE1),  // shift
        (0x0004_0000, 0xE0),  // control
        (0x0008_0000, 0xE2),  // option
        (0x0010_0000, 0xE3),  // command
    ]
    public static let capsLockUsage: UInt32 = 0x39
}

/// What a toolbar control does, so the window and the tests agree.
public enum ControlAction: Equatable, Sendable {
    case press(HardwareButton)
    case rotate(clockwise: Bool)
    case screenshot
    /// No backend path yet (a gap for IOS-E5 or Core): the window says so.
    case unsupported(String)

    public static func action(for control: DeviceControl) -> ControlAction {
        switch control {
        case .rotateLeft: return .rotate(clockwise: false)
        case .rotateRight: return .rotate(clockwise: true)
        case .home: return .press(.home)
        case .lock: return .press(.lock)
        case .volumeUp: return .press(.volumeUp)
        case .volumeDown: return .press(.volumeDown)
        case .screenshot: return .screenshot
        case .shake: return .unsupported("Shake needs a motion event, which the simulator bridge cannot send yet.")
        }
    }
}

/// How often the window asks for a frame. It aims for `targetFPS`, subtracting the time the last frame took, and backs
/// off (doubling, to `maxDelay`) while frames fail, for example while the device boots.
public struct FramePacer: Equatable, Sendable {
    public var targetFPS: Double
    public var maxDelay: Double
    public private(set) var failures = 0

    public init(targetFPS: Double = 20, maxDelay: Double = 2) {
        self.targetFPS = targetFPS
        self.maxDelay = maxDelay
    }

    /// The pause before the next request, in seconds.
    public mutating func delay(lastDuration: Double, succeeded: Bool) -> Double {
        if succeeded {
            failures = 0
            return max(0.005, 1 / targetFPS - lastDuration)
        }
        failures += 1
        return min(maxDelay, 0.25 * pow(2, Double(min(failures - 1, 6))))
    }
}
