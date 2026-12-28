import Foundation

/// A device model as `devicelab-emu/1` offers it: DeviceLab's sizes (DL-15, `ios_sim/catalog.json`), each on a fixed
/// display, made from the CoreSimulator device type that has that size.
public struct ModelProfile: Equatable, Sendable {
    public var id: String
    public var name: String
    /// `phone` or `tablet`, as the protocol's `kind`.
    public var kind: String
    /// The device type's identifier after `com.apple.CoreSimulator.SimDeviceType.`.
    public var deviceType: String
    public var display: Display

    public var deviceTypeIdentifier: String { ModelProfile.typePrefix + deviceType }

    public static let typePrefix = "com.apple.CoreSimulator.SimDeviceType."

    /// DL-15's iPhone and iPad sizes, in the order `hello` lists them (the plain iPhone first: it is the default).
    public static let all: [ModelProfile] = [
        ModelProfile(id: "iphone", name: "iPhone", kind: "phone", deviceType: "iPhone-16",
                     display: Display(widthPixels: 1179, heightPixels: 2556, scale: 3)),
        ModelProfile(id: "iphone-pro-max", name: "iPhone Pro Max", kind: "phone", deviceType: "iPhone-16-Pro-Max",
                     display: Display(widthPixels: 1320, heightPixels: 2868, scale: 3)),
        ModelProfile(id: "iphone-se", name: "iPhone SE", kind: "phone", deviceType: "iPhone-SE-3rd-generation",
                     display: Display(widthPixels: 750, heightPixels: 1334, scale: 2)),
        ModelProfile(id: "ipad-mini", name: "iPad mini", kind: "tablet", deviceType: "iPad-mini-A17-Pro",
                     display: Display(widthPixels: 1488, heightPixels: 2266, scale: 2)),
        ModelProfile(id: "ipad", name: "iPad", kind: "tablet", deviceType: "iPad-Pro-11-inch-M4-8GB",
                     display: Display(widthPixels: 1668, heightPixels: 2420, scale: 2)),
        ModelProfile(id: "ipad-air-11-m2", name: "iPad Air 11-inch (M2)", kind: "tablet", deviceType: "iPad-Air-11-inch-M2",
                     display: Display(widthPixels: 1640, heightPixels: 2360, scale: 2)),
        ModelProfile(id: "ipad-pro-13", name: "iPad Pro 13-inch", kind: "tablet", deviceType: "iPad-Pro-13-inch-M4-8GB",
                     display: Display(widthPixels: 2064, heightPixels: 2752, scale: 2)),
    ]

    /// The buttons every model offers: the names `input_button` takes. `shake` is not a HID button: it is the device's
    /// motion event (`DeviceManager.shake`, what the window's Shake does), so `input_button` routes it there.
    public static let buttons = ["home", "power", "volume_up", "volume_down", "shake", "siri"]

    /// `input_button`'s button names onto the simulator's HID buttons. `shake` has none (nil).
    public static func hardwareButton(named name: String) -> HardwareButton? {
        switch name {
        case "home": return .home
        case "power": return .lock
        case "volume_up": return .volumeUp
        case "volume_down": return .volumeDown
        case "siri": return .siri
        default: return nil
        }
    }
}

/// What the backend can make, in `devicelab-emu/1`'s words: images are the installed iOS runtimes, models are the
/// DL-15 sizes whose device type this Xcode has.
public struct ProtocolCatalog: Equatable, Sendable {
    public struct Image: Equatable, Sendable {
        public var id: String
        public var runtime: Runtime
    }

    public struct Model: Equatable, Sendable {
        public var profile: ModelProfile
        public var deviceModel: DeviceModel
    }

    public var images: [Image]
    public var models: [Model]

    public init(_ catalog: BackendCatalog) {
        images = catalog.runtimes.map { Image(id: ProtocolCatalog.imageID(for: $0), runtime: $0) }
        models = ModelProfile.all.compactMap { profile in
            catalog.models.first { $0.identifier == profile.deviceTypeIdentifier }.map { Model(profile: profile, deviceModel: $0) }
        }
    }

    /// "ios-18.4" for iOS 18.4: lower case, from the runtime's version.
    public static func imageID(for runtime: Runtime) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._-")
        let version = String(runtime.version.lowercased().map { allowed.contains($0) ? $0 : "-" })
        return "ios-" + version
    }

    public func image(_ id: String) -> Image? { images.first { $0.id == id } }
    public func model(_ id: String) -> Model? { models.first { $0.profile.id == id } }
}

/// The host as `hello` reports it.
enum HostInfo {
    static var os: String {
        #if os(macOS)
        return "macos"
        #elseif os(Windows)
        return "windows"
        #else
        return "linux"
        #endif
    }

    static var arch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}
