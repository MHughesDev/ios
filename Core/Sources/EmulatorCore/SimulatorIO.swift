import Foundation

public enum FrameFormat: String, Codable, Sendable {
    case jpeg
    case png
}

public struct FrameRequest: Equatable, Sendable {
    public var format: FrameFormat
    /// 0...1, JPEG only.
    public var quality: Double
    /// Scale down to at most this many pixels wide; 0 keeps the screen's size.
    public var maxWidth: Int

    public init(format: FrameFormat = .jpeg, quality: Double = 0.7, maxWidth: Int = 0) {
        self.format = format
        self.quality = quality
        self.maxWidth = maxWidth
    }
}

public struct Frame: Equatable, Sendable {
    public var data: Data
    public var format: FrameFormat
    /// The screen's size in pixels (before any `maxWidth` scaling).
    public var width: Int
    public var height: Int

    public init(data: Data, format: FrameFormat, width: Int, height: Int) {
        self.data = data
        self.format = format
        self.width = width
        self.height = height
    }
}

public enum TouchPhase: String, Codable, Sendable {
    case down
    case move
    case up
}

/// A hardware button the simulator's HID can press. The toolbar's `DeviceControl`s map onto these.
public enum HardwareButton: String, Codable, Sendable, CaseIterable {
    case home
    case lock
    case side
    case siri
    case applePay = "apple_pay"
    case volumeUp = "volume_up"
    case volumeDown = "volume_down"
}

/// Screen and input for one booted simulator. It is the only thing that needs CoreSimulator's private API, so it is
/// behind this protocol: the implementation is the `CoreSimulatorBridge` module (macOS only), and tests use fakes.
///
/// Touch coordinates are fractions of the screen, 0...1, from the top left. Keys are USB HID keyboard usages (page 7).
public protocol SimulatorIOSession: Sendable {
    func frame(_ request: FrameRequest) throws -> Frame
    func touch(phase: TouchPhase, x: Double, y: Double) throws
    func key(usage: UInt32, down: Bool) throws
    func button(_ button: HardwareButton, down: Bool) throws
}

public protocol SimulatorIOProvider: Sendable {
    /// Opens the session for a simulator in `deviceSet`. Throws `BackendError.unsupportedXcode` (the version guard) or
    /// `BackendError.unavailable` (a private API is missing) instead of crashing.
    func openSession(deviceSet: URL, udid: String, xcode: XcodeVersion?) throws -> any SimulatorIOSession
}

/// Reads a frame's size from a PNG or JPEG header, for frames that did not come from the bridge.
public enum ImageSize {
    public static func read(_ data: Data) -> (width: Int, height: Int)? {
        let b = [UInt8](data.prefix(64 * 1024))
        if b.count >= 24, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 {
            func be(_ at: Int) -> Int { Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3]) }
            return (be(16), be(20))
        }
        guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 9 < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }
            if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) { i += 2; continue }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            // SOF0...SOF15 except DHT (C4), JPG (C8) and DAC (CC).
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                let height = Int(b[i + 5]) << 8 | Int(b[i + 6])
                let width = Int(b[i + 7]) << 8 | Int(b[i + 8])
                return (width, height)
            }
            i += 2 + length
        }
        return nil
    }
}
