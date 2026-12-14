import Foundation

/// The kind of device a model is: the window draws a phone or a tablet.
public enum DeviceFamily: String, Codable, Sendable, CaseIterable {
    case phone
    case pad
}

/// A simulator device model, named by its CoreSimulator device type.
public struct DeviceModel: Codable, Hashable, Sendable {
    /// The CoreSimulator device type identifier, e.g. `com.apple.CoreSimulator.SimDeviceType.iPhone-16`.
    public var identifier: String
    /// What the user sees, e.g. "iPhone 16".
    public var name: String
    public var family: DeviceFamily

    public init(identifier: String, name: String, family: DeviceFamily) {
        self.identifier = identifier
        self.name = name
        self.family = family
    }
}

/// An iOS runtime installed with Xcode, named by its CoreSimulator runtime identifier.
public struct Runtime: Codable, Hashable, Sendable {
    /// e.g. `com.apple.CoreSimulator.SimRuntime.iOS-18-4`.
    public var identifier: String
    /// e.g. "18.4".
    public var version: String

    public init(identifier: String, version: String) {
        self.identifier = identifier
        self.version = version
    }

    /// "iOS 18.4".
    public var displayName: String { "iOS \(version)" }
}

/// The screen: its size in pixels and the scale that turns pixels into points.
public struct Display: Codable, Hashable, Sendable {
    public var widthPixels: Int
    public var heightPixels: Int
    public var scale: Int

    public init(widthPixels: Int, heightPixels: Int, scale: Int) {
        self.widthPixels = widthPixels
        self.heightPixels = heightPixels
        self.scale = scale
    }

    public var widthPoints: Double { Double(widthPixels) / Double(max(scale, 1)) }
    public var heightPoints: Double { Double(heightPixels) / Double(max(scale, 1)) }

    /// The same screen turned a quarter: width and height swap.
    public var rotated: Display { Display(widthPixels: heightPixels, heightPixels: widthPixels, scale: scale) }
}

/// What a device is made of. DeviceLab chooses it (ADR-0030: DeviceLab decides resources); the emulator applies it
/// and reports what it actually got.
public struct DeviceSpec: Codable, Hashable, Sendable {
    public var model: DeviceModel
    public var runtime: Runtime
    public var display: Display
    /// A simulator has no CPU or memory limit of its own: it runs as processes on the Mac and shares its CPU, memory
    /// and disk. This note says so to the user and to DeviceLab instead of pretending to enforce a limit.
    public var resourcesNote: String

    public static let sharedResourcesNote =
        "A simulator shares the Mac's CPU, memory and disk; it has no limits of its own."

    public init(model: DeviceModel, runtime: Runtime, display: Display, resourcesNote: String = DeviceSpec.sharedResourcesNote) {
        self.model = model
        self.runtime = runtime
        self.display = display
        self.resourcesNote = resourcesNote
    }

    /// Checks what can be checked without a Mac: names present, a positive screen and a scale of 1 to 3.
    public func validate() throws {
        if model.identifier.isEmpty { throw SpecError.invalid("the model has no identifier") }
        if runtime.identifier.isEmpty { throw SpecError.invalid("the runtime has no identifier") }
        if display.widthPixels <= 0 || display.heightPixels <= 0 {
            throw SpecError.invalid("the display must be larger than 0×0 pixels")
        }
        if !(1...3).contains(display.scale) { throw SpecError.invalid("the display scale must be 1, 2 or 3") }
    }
}

public enum SpecError: Error, Equatable, CustomStringConvertible {
    case invalid(String)

    public var description: String {
        switch self {
        case .invalid(let why): return "invalid device spec: \(why)"
        }
    }
}
