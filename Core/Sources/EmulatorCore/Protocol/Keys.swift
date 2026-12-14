import Foundation

/// W3C `KeyboardEvent.key` values to USB HID keyboard usages (usage page 7), which is what the simulator's HID takes
/// (`SimulatorIOSession.key`). The layout is US: a character that needs Shift there is sent with Shift held.
public enum KeyMap {
    public struct Stroke: Equatable, Sendable {
        public var usage: UInt32
        public var shift: Bool
    }

    public static let leftControl: UInt32 = 0xE0
    public static let leftShift: UInt32 = 0xE1
    public static let leftAlt: UInt32 = 0xE2
    public static let leftMeta: UInt32 = 0xE3

    /// The usages the `modifiers` of a key or pointer event hold down. Nil for a name that is not a modifier.
    public static func modifier(_ name: String) -> UInt32? {
        switch name {
        case "Control": return leftControl
        case "Shift": return leftShift
        case "Alt": return leftAlt
        case "Meta": return leftMeta
        default: return nil
        }
    }

    private static let named: [String: UInt32] = {
        var table: [String: UInt32] = [
            "Enter": 0x28, "Escape": 0x29, "Backspace": 0x2A, "Tab": 0x2B, " ": 0x2C, "CapsLock": 0x39,
            "PrintScreen": 0x46, "ScrollLock": 0x47, "Pause": 0x48, "Insert": 0x49, "Home": 0x4A, "PageUp": 0x4B,
            "Delete": 0x4C, "End": 0x4D, "PageDown": 0x4E, "ArrowRight": 0x4F, "ArrowLeft": 0x50, "ArrowDown": 0x51,
            "ArrowUp": 0x52, "NumLock": 0x53, "ContextMenu": 0x65,
            "Control": leftControl, "Shift": leftShift, "Alt": leftAlt, "Meta": leftMeta,
        ]
        for n in 1...12 { table["F\(n)"] = UInt32(0x39 + n) }
        for n in 13...24 { table["F\(n)"] = UInt32(0x68 + n - 13) }
        return table
    }()

    // The US layout's punctuation: unshifted character, shifted character, usage.
    private static let punctuation: [(Character, Character, UInt32)] = [
        ("-", "_", 0x2D), ("=", "+", 0x2E), ("[", "{", 0x2F), ("]", "}", 0x30), ("\\", "|", 0x31), (";", ":", 0x33),
        ("'", "\"", 0x34), ("`", "~", 0x35), (",", "<", 0x36), (".", ">", 0x37), ("/", "?", 0x38),
    ]
    private static let shiftedDigits: [Character] = ["!", "@", "#", "$", "%", "^", "&", "*", "("]

    /// The stroke that types `character`, nil when the US layout has no key for it.
    public static func stroke(for character: Character) -> Stroke? {
        if character == "\n" || character == "\r\n" { return Stroke(usage: 0x28, shift: false) }
        if character == "\t" { return Stroke(usage: 0x2B, shift: false) }
        if character == " " { return Stroke(usage: 0x2C, shift: false) }
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first, scalar.isASCII else { return nil }
        let value = scalar.value
        switch value {
        case 0x61...0x7A: return Stroke(usage: 0x04 + (value - 0x61), shift: false)
        case 0x41...0x5A: return Stroke(usage: 0x04 + (value - 0x41), shift: true)
        case 0x31...0x39: return Stroke(usage: 0x1E + (value - 0x31), shift: false)
        case 0x30: return Stroke(usage: 0x27, shift: false)
        default: break
        }
        if let index = shiftedDigits.firstIndex(of: character) { return Stroke(usage: 0x1E + UInt32(index), shift: true) }
        if character == ")" { return Stroke(usage: 0x27, shift: true) }
        for (plain, shifted, usage) in punctuation {
            if character == plain { return Stroke(usage: usage, shift: false) }
            if character == shifted { return Stroke(usage: usage, shift: true) }
        }
        return nil
    }

    /// The stroke for a W3C key value: one character, or a named key.
    public static func stroke(forKey key: String) -> Stroke? {
        if let usage = named[key] { return Stroke(usage: usage, shift: false) }
        guard key.count == 1, let character = key.first else { return nil }
        return stroke(for: character)
    }
}
