import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The extended controls' values (IOS-E5): what the window's panels and `devicelab-emu/1`'s extended-control methods
/// both hand to `DeviceManager`, and the backend turns into `simctl` calls. Pure and Foundation only.

// MARK: Location

public struct Coordinate: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90.0...90.0).contains(latitude) && (-180.0...180.0).contains(longitude)
    }

    /// The `lat,lon` form `simctl location` takes. Never exponent notation.
    public var simctlText: String { "\(Coordinate.format(latitude)),\(Coordinate.format(longitude))" }

    public static func format(_ value: Double) -> String {
        var text = String(format: "%.7f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }
}

/// A route to play: at least two waypoints and a speed in metres per second.
public struct Route: Equatable, Sendable {
    /// The most waypoints one `simctl location start` gets (they are command-line arguments).
    public static let maxWaypoints = 500
    public static let speedRange: ClosedRange<Double> = 0.1...1000

    public var waypoints: [Coordinate]
    /// Metres per second.
    public var speed: Double

    public init(waypoints: [Coordinate], speed: Double) {
        self.waypoints = waypoints
        self.speed = speed
    }

    public func validate() throws {
        guard waypoints.count >= 2 else { throw BackendError.failed("a route needs at least two waypoints") }
        guard waypoints.allSatisfy(\.isValid) else { throw BackendError.failed("a waypoint is not a latitude and longitude") }
        guard speed.isFinite, Route.speedRange.contains(speed) else {
            throw BackendError.failed("the speed is 0.1 to 1000 metres per second")
        }
    }

    /// At most `maxWaypoints`, spread evenly along the list, the first and the last always kept.
    public func downsampled() -> Route {
        guard waypoints.count > Route.maxWaypoints else { return self }
        let last = waypoints.count - 1
        let picked = (0..<Route.maxWaypoints).map { index -> Coordinate in
            waypoints[Int((Double(index) * Double(last) / Double(Route.maxWaypoints - 1)).rounded())]
        }
        return Route(waypoints: picked, speed: speed)
    }

    /// `devicelab-emu/1`'s `set_location_route` speeds, the window's presets by their protocol names.
    public static let protocolSpeeds: [String] = ["walk", "run", "cycle", "drive", "freeway"]

    /// The metres per second of one of `protocolSpeeds`; nil for any other name. The same figures as `presets`.
    public static func metersPerSecond(forSpeedNamed name: String) -> Double? {
        presets.first { $0.name.lowercased() == name }?.metersPerSecond
    }

    /// The common speeds the window offers, in metres per second.
    public static let presets: [RoutePreset] = [
        RoutePreset(name: "Walk", metersPerSecond: 1.4), RoutePreset(name: "Run", metersPerSecond: 3.0),
        RoutePreset(name: "Cycle", metersPerSecond: 6.0), RoutePreset(name: "Drive", metersPerSecond: 15.0),
        RoutePreset(name: "Freeway", metersPerSecond: 30.0),
    ]
}

public struct RoutePreset: Identifiable, Equatable, Sendable {
    public let name: String
    public let metersPerSecond: Double
    public var id: String { name }

    public init(name: String, metersPerSecond: Double) {
        self.name = name
        self.metersPerSecond = metersPerSecond
    }
}

public enum RouteFile {
    /// A route from a GPX file's track points (`trkpt`), route points (`rtept`) or, failing those, waypoints (`wpt`),
    /// in document order. Only the `lat` and `lon` attributes are read.
    public static func parseGPX(_ data: Data) throws -> [Coordinate] {
        let reader = GPXReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            throw BackendError.failed("the file is not valid GPX: \(parser.parserError?.localizedDescription ?? "unreadable")")
        }
        let points = !reader.track.isEmpty ? reader.track : (!reader.route.isEmpty ? reader.route : reader.waypoints)
        guard !points.isEmpty else { throw BackendError.failed("the GPX file has no track, route or waypoints") }
        return points
    }

    private final class GPXReader: NSObject, XMLParserDelegate {
        var track: [Coordinate] = []
        var route: [Coordinate] = []
        var waypoints: [Coordinate] = []

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String]
        ) {
            guard let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) else { return }
            let point = Coordinate(latitude: lat, longitude: lon)
            guard point.isValid else { return }
            switch elementName {
            case "trkpt": track.append(point)
            case "rtept": route.append(point)
            case "wpt": waypoints.append(point)
            default: break
            }
        }
    }
}

// MARK: Appearance

public enum Appearance: String, CaseIterable, Sendable {
    case light
    case dark
}

// MARK: Status bar and battery

public enum BatteryState: String, CaseIterable, Sendable {
    case charging, charged, discharging
}

/// `simctl status_bar override`: every field is optional, and fields not given keep their earlier override.
public struct StatusBarOverride: Equatable, Sendable {
    public static let dataNetworks = ["hide", "wifi", "3g", "4g", "lte", "lte-a", "lte+", "5g", "5g+", "5g-uwb", "5g-uc"]
    public static let wifiModes = ["searching", "failed", "active"]
    public static let cellularModes = ["notSupported", "searching", "failed", "active"]

    public var time: String?
    public var dataNetwork: String?
    public var wifiMode: String?
    public var wifiBars: Int?
    public var cellularMode: String?
    public var cellularBars: Int?
    public var operatorName: String?
    public var batteryState: BatteryState?
    public var batteryLevel: Int?

    public init(
        time: String? = nil, dataNetwork: String? = nil, wifiMode: String? = nil, wifiBars: Int? = nil,
        cellularMode: String? = nil, cellularBars: Int? = nil, operatorName: String? = nil,
        batteryState: BatteryState? = nil, batteryLevel: Int? = nil
    ) {
        self.time = time
        self.dataNetwork = dataNetwork
        self.wifiMode = wifiMode
        self.wifiBars = wifiBars
        self.cellularMode = cellularMode
        self.cellularBars = cellularBars
        self.operatorName = operatorName
        self.batteryState = batteryState
        self.batteryLevel = batteryLevel
    }

    public var isEmpty: Bool { arguments.isEmpty }

    public func validate() throws {
        func bad(_ what: String) -> BackendError { .failed("status bar: \(what)") }
        if let time, time.isEmpty || time.count > 64 { throw bad("time is 1 to 64 characters") }
        if let dataNetwork, !Self.dataNetworks.contains(dataNetwork) { throw bad("data network \(dataNetwork) is not one simctl knows") }
        if let wifiMode, !Self.wifiModes.contains(wifiMode) { throw bad("wifi mode is searching, failed or active") }
        if let wifiBars, !(0...3).contains(wifiBars) { throw bad("wifi bars are 0 to 3") }
        if let cellularMode, !Self.cellularModes.contains(cellularMode) { throw bad("cellular mode is notSupported, searching, failed or active") }
        if let cellularBars, !(0...4).contains(cellularBars) { throw bad("cellular bars are 0 to 4") }
        if let operatorName, operatorName.count > 64 { throw bad("the operator name is at most 64 characters") }
        if let batteryLevel, !(0...100).contains(batteryLevel) { throw bad("battery level is 0 to 100") }
    }

    /// The `simctl status_bar <udid> override` flags for the fields that are set.
    public var arguments: [String] {
        var out: [String] = []
        if let time { out += ["--time", time] }
        if let dataNetwork { out += ["--dataNetwork", dataNetwork] }
        if let wifiMode { out += ["--wifiMode", wifiMode] }
        if let wifiBars { out += ["--wifiBars", String(wifiBars)] }
        if let cellularMode { out += ["--cellularMode", cellularMode] }
        if let cellularBars { out += ["--cellularBars", String(cellularBars)] }
        if let operatorName { out += ["--operatorName", operatorName] }
        if let batteryState { out += ["--batteryState", batteryState.rawValue] }
        if let batteryLevel { out += ["--batteryLevel", String(batteryLevel)] }
        return out
    }
}

// MARK: Push, privacy, URLs

public enum PushPayload {
    /// The most APNs allows and the protocol takes, as compact JSON.
    public static let maxBytes = 4096

    /// Checks a payload given as JSON text and returns it as it should be written for `simctl push`.
    public static func validate(_ json: Data) throws -> Data {
        guard let value = try? JSONValue.decode(json), case let .object(object) = value else {
            throw BackendError.failed("the push payload is not a JSON object")
        }
        guard case .object? = object["aps"] else { throw BackendError.failed("the push payload needs an \"aps\" object") }
        let compact = value.encoded()
        guard compact.count <= maxBytes else {
            throw BackendError.failed("the push payload is \(compact.count) bytes; the most is \(maxBytes)")
        }
        return compact
    }

    /// A starting payload for the window.
    public static let sample = """
        {
          "aps": {
            "alert": {"title": "Hello", "body": "A push notification from the iOS Emulator"},
            "sound": "default"
          }
        }
        """
}

public enum PrivacyService: String, CaseIterable, Sendable {
    case all, calendar, contacts
    case contactsLimited = "contacts-limited"
    case location
    case locationAlways = "location-always"
    case photos
    case photosAdd = "photos-add"
    case mediaLibrary = "media-library"
    case microphone, motion, reminders, siri

    public var title: String {
        switch self {
        case .all: return "All services"
        case .calendar: return "Calendar"
        case .contacts: return "Contacts"
        case .contactsLimited: return "Contacts (limited)"
        case .location: return "Location (while using)"
        case .locationAlways: return "Location (always)"
        case .photos: return "Photos"
        case .photosAdd: return "Photos (add only)"
        case .mediaLibrary: return "Media library"
        case .microphone: return "Microphone"
        case .motion: return "Motion"
        case .reminders: return "Reminders"
        case .siri: return "Siri"
        }
    }
}

public enum PrivacyAction: String, CaseIterable, Sendable {
    case grant, revoke, reset
}

public enum OpenURL {
    /// A URL with a scheme, as `simctl openurl` takes it. A leading dash would read as an option, and a control
    /// character has no place in a URL.
    public static func validate(_ text: String) throws {
        guard !text.isEmpty, text.utf8.count <= 8192, !text.hasPrefix("-"),
            text.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F }),
            text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil
        else { throw BackendError.failed("\(text.prefix(80)) is not a URL with a scheme") }
    }
}

// MARK: Pasteboard

public enum Clipboard {
    /// The most text the clipboard methods take, as UTF-8.
    public static let maxBytes = 1_048_576

    static func checkSize(_ count: Int) throws {
        guard count <= maxBytes else { throw BackendError.failed("Clipboard text exceeds 1 MiB.") }
    }
}

// MARK: Biometrics

/// The biometric sensor a model has. Simulator.app decides it from the device type; so does the emulator.
public enum BiometricKind: String, Sendable {
    case faceID = "face_id"
    case touchID = "touch_id"

    public var title: String { self == .faceID ? "Face ID" : "Touch ID" }

    /// Touch ID: the iPhone SE and older Home-button iPhones, the iPad mini, the iPad Air and the plain iPad. Face ID:
    /// every other iPhone and the iPad Pro. `identifier` is a CoreSimulator device type identifier (or a name).
    public static func forModel(_ identifier: String) -> BiometricKind {
        let name = identifier.replacingOccurrences(of: ModelProfile.typePrefix, with: "")
        let touch = ["iPhone-SE", "iPhone-8", "iPhone-7", "iPhone-6", "iPad-mini", "iPad-Air", "iPad-9th", "iPad-10th", "iPad-A16"]
        if touch.contains(where: { name.hasPrefix($0) }) { return .touchID }
        return .faceID
    }
}

public enum BiometricAction: String, CaseIterable, Sendable {
    case enroll, unenroll, match, nonmatch
}

/// How Simulator.app does biometrics, isolated here because none of it is public API: it sets and posts Darwin
/// notifications that the simulator's BiometricKit simulation listens for, which `simctl spawn <udid> notifyutil`
/// can do too. The names were read off Simulator.app (Features > Face ID / Touch ID) and are what Fastlane,
/// Detox and idb use; Apple may change them in any Xcode, and nothing here can tell (a notification nobody listens
/// to succeeds). The step list is data so that a change is one edit, and the real-Mac check catches a rename.
public enum BiometricNotifications {
    public static let enrollment = "com.apple.BiometricKit.enrollmentChanged"

    /// The `notifyutil` argument lists to run in the simulator, in order.
    public static func steps(_ kind: BiometricKind, _ action: BiometricAction) -> [[String]] {
        let sensor = kind == .faceID ? "pearl" : "fingerTouch"
        switch action {
        case .enroll: return [["-s", enrollment, "1"], ["-p", enrollment]]
        case .unenroll: return [["-s", enrollment, "0"], ["-p", enrollment]]
        case .match: return [["-p", "com.apple.BiometricKit_Sim.\(sensor).match"]]
        case .nonmatch: return [["-p", "com.apple.BiometricKit_Sim.\(sensor).nomatch"]]
        }
    }
}

// MARK: Network conditions

/// What the emulator can honestly do about network conditions: nothing, and why. `simctl` has no network shaping;
/// a simulator uses the Mac's network stack directly, so shaping means shaping the whole Mac (Network Link
/// Conditioner, needs administrator rights) or routing the simulator's traffic through a proxy (only the traffic
/// that honours the system proxy, and it changes the Mac's network settings). The emulator does neither, because
/// both reach outside the simulator. The window explains this, and `devicelab-emu/1` does not declare `set_network`.
public enum NetworkConditions {
    public static let isSupported = false
    public static let reason =
        "The iOS Simulator has no network conditions of its own: simctl cannot throttle or cut a simulator's network, "
        + "because the simulator uses the Mac's network directly."
    public static let alternatives: [String] = [
        "Network Link Conditioner (Xcode's \"Additional Tools for Xcode\" download, then System Settings) shapes the whole Mac, "
            + "simulators included, and needs administrator rights.",
        "A throttling proxy such as Charles or Proxyman, with the Mac's system proxy pointing at it, shapes the traffic "
            + "that honours the system proxy.",
        "For an app under test, a URLProtocol or a local stub server can simulate slow or failing responses without leaving the app.",
    ]
}

// MARK: Motion

public enum MotionNotifications {
    /// What Simulator.app's Shake Gesture posts; UIKit in the simulator turns it into a motion event. Not public API: a
    /// notification nobody listens to still succeeds, so a rename shows up only in the real-Mac check.
    public static let shake = "com.apple.UIKit.SimulatorShake"
}
