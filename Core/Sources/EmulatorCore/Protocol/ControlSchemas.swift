import Foundation

/// The extended controls' parameter checks (`devicelab-emu/1`, "Extended controls"): a hand-written mirror of DeviceLab's
/// `controls.schema.json`, vendored in `Core/conformance/v1/schemas/`. Each function is one definition of that file
/// (`set_location`, `set_battery`, ...); a request that does not satisfy it is `bad_params`, answered before the
/// device is looked at. The schema is normative: `ControlSchemasTests` runs this code and the vendored schema over the
/// same table of requests and fails if they ever disagree, so moving to a newer schema shows up in CI.
///
/// Like the schema, a `null` is a value of the wrong type (not an absent one), and parameters a definition does not
/// name are ignored.
enum ControlSchemas {
    static let bundleIDPattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$")

    // MARK: Building blocks

    static func device(_ p: Params) throws -> String {
        let id = try p.string("device")
        guard EmulatorControlServer.matches(EmulatorControlServer.deviceIDPattern, id) else {
            throw EmuError.badParams("device is 1 to 64 letters, digits, dots, dashes and underscores, starting with a letter or digit.")
        }
        return id
    }

    private static func number(_ p: Params, _ key: String, _ range: ClosedRange<Double>? = nil, required: Bool = true) throws -> Double? {
        guard let value = p.object[key] else {
            if required { throw EmuError.badParams("\(key) is required.") }
            return nil
        }
        guard let number = value.doubleValue, number.isFinite else { throw EmuError.badParams("\(key) must be a number.") }
        if let range, !range.contains(number) {
            throw EmuError.badParams("\(key) must be \(Coordinate.format(range.lowerBound)) to \(Coordinate.format(range.upperBound)).")
        }
        return number
    }

    private static func percent(_ value: JSONValue?, _ key: String, required: Bool = true) throws -> Int? {
        guard let value else {
            if required { throw EmuError.badParams("\(key) is required.") }
            return nil
        }
        guard let number = Params.integer(value), (0...100).contains(number) else {
            throw EmuError.badParams("\(key) must be a whole number from 0 to 100.")
        }
        return number
    }

    private static func choice<T: RawRepresentable>(_ value: JSONValue?, _ key: String, _ type: T.Type, _ all: [T]) throws -> T
    where T.RawValue == String {
        guard let value else { throw EmuError.badParams("\(key) is required.") }
        guard case let .string(text) = value, let found = T(rawValue: text), all.contains(where: { $0.rawValue == text }) else {
            let names = all.map(\.rawValue).joined(separator: ", ")
            throw EmuError.badParams("\(key) must be one of \(names).")
        }
        return found
    }

    private static func inList(_ value: JSONValue?, _ key: String, _ allowed: [String]) throws -> String? {
        guard let value else { return nil }
        guard case let .string(text) = value, allowed.contains(text) else {
            throw EmuError.badParams("\(key) must be one of \(allowed.joined(separator: ", ")).")
        }
        return text
    }

    static func bundleID(_ p: Params) throws -> String {
        let id = try p.string("bundle_id")
        guard EmulatorControlServer.matches(bundleIDPattern, id) else {
            throw EmuError.badParams("bundle_id is a bundle identifier: letters, digits, dots and dashes.")
        }
        return id
    }

    // MARK: One function per definition

    static func setLocation(_ p: Params) throws -> (device: String, point: Coordinate) {
        let device = try device(p)
        let latitude = try number(p, "latitude", -90...90)!
        let longitude = try number(p, "longitude", -180...180)!
        _ = try number(p, "altitude", required: false)
        _ = try number(p, "accuracy", 0...Double.greatestFiniteMagnitude, required: false)
        return (device, Coordinate(latitude: latitude, longitude: longitude))
    }

    static func setAppearance(_ p: Params) throws -> (device: String, appearance: Appearance, increasedContrast: Bool?) {
        let device = try device(p)
        let appearance = try choice(p.object["appearance"], "appearance", Appearance.self, Appearance.allCases)
        var contrast: Bool?
        if let value = p.object["increased_contrast"] {
            guard case let .bool(flag) = value else { throw EmuError.badParams("increased_contrast must be true or false.") }
            contrast = flag
        }
        return (device, appearance, contrast)
    }

    static func openURL(_ p: Params) throws -> (device: String, url: String) {
        let device = try device(p)
        guard case let .string(url)? = p.object["url"] else { throw EmuError.badParams("url must be a string.") }
        guard url.utf8.count <= 8192, url.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:[^\\s]+$", options: .regularExpression) != nil else {
            throw EmuError.badParams("url must be an absolute URL: a scheme, a colon, then the rest (at most 8192 characters).")
        }
        // The schema stops at "absolute"; which schemes are opened is the emulator's choice (`OpenURL.validate` also
        // refuses a leading dash and control characters).
        do { try OpenURL.validate(url) } catch { throw EmuError.badParams("\(url.prefix(80)) is not a URL this emulator opens.") }
        return (device, url)
    }

    static func setLocationRoute(_ p: Params) throws -> (device: String, route: Route) {
        let device = try device(p)
        guard case let .array(raw)? = p.object["points"] else { throw EmuError.badParams("points must be an array.") }
        guard (2...10000).contains(raw.count) else { throw EmuError.badParams("points must hold 2 to 10000 points.") }
        let points = try raw.map { item -> Coordinate in
            guard case let .object(point) = item else { throw EmuError.badParams("a point must be an object with lat and lon.") }
            let params = Params(point)
            return Coordinate(
                latitude: try number(params, "lat", -90...90)!, longitude: try number(params, "lon", -180...180)!)
        }
        guard case let .string(name)? = p.object["speed"], let speed = Route.metersPerSecond(forSpeedNamed: name) else {
            throw EmuError.badParams("speed must be one of \(Route.protocolSpeeds.joined(separator: ", ")).")
        }
        return (device, Route(waypoints: points, speed: speed))
    }

    static func setOrientation(_ p: Params) throws -> (device: String, orientation: PhoneOrientation) {
        let device = try device(p)
        guard case let .string(name)? = p.object["orientation"], let orientation = PhoneOrientation(protocolName: name) else {
            throw EmuError.badParams(
                "orientation must be one of portrait, landscape_left, landscape_right, portrait_upside_down.")
        }
        return (device, orientation)
    }

    static func setBattery(_ p: Params) throws -> (device: String, level: Int, state: BatteryState) {
        let device = try device(p)
        let level = try percent(p.object["level"], "level")!
        let state = try choice(p.object["state"], "state", BatteryState.self, BatteryState.allCases)
        return (device, level, state)
    }

    static func pushNotification(_ p: Params) throws -> (device: String, bundleID: String, payload: Data) {
        let device = try device(p)
        let bundle = try bundleID(p)
        guard case let .object(payload)? = p.object["payload"] else { throw EmuError.badParams("payload must be an object.") }
        guard case .object? = payload["aps"] else { throw EmuError.badParams("payload must hold an aps object.") }
        let compact = JSONValue.object(payload).encoded()
        guard compact.count <= PushPayload.maxBytes else {
            throw EmuError.badParams("payload is \(compact.count) bytes as compact JSON; the most is \(PushPayload.maxBytes).")
        }
        return (device, bundle, compact)
    }

    static func setPermission(_ p: Params) throws -> (device: String, bundleID: String, service: PrivacyService, action: PrivacyAction) {
        let device = try device(p)
        let bundle = try bundleID(p)
        let service = try choice(p.object["service"], "service", PrivacyService.self, PrivacyService.allCases)
        let action = try choice(p.object["action"], "action", PrivacyAction.self, PrivacyAction.allCases)
        return (device, bundle, service, action)
    }

    /// `set_status_bar`: exactly one of `clear: true` and a non-empty `override`.
    enum StatusBarRequest {
        case clear
        case override(StatusBarOverride)
    }

    static func setStatusBar(_ p: Params) throws -> (device: String, request: StatusBarRequest) {
        let device = try device(p)
        let hasClear = p.object["clear"] != nil, hasOverride = p.object["override"] != nil
        if hasClear {
            guard p.object["clear"] == .bool(true) else { throw EmuError.badParams("clear must be true.") }
            guard !hasOverride else { throw EmuError.badParams("Give clear or override, not both.") }
            return (device, .clear)
        }
        guard case let .object(raw)? = p.object["override"] else {
            throw EmuError.badParams(hasOverride ? "override must be an object." : "Give clear: true or an override object.")
        }
        guard !raw.isEmpty else { throw EmuError.badParams("override needs at least one field.") }
        var out = StatusBarOverride()
        if let value = raw["time"] {
            guard case let .string(text) = value, (1...64).contains(text.unicodeScalars.count) else {
                throw EmuError.badParams("override.time must be 1 to 64 characters.")
            }
            out.time = text
        }
        out.dataNetwork = try inList(raw["data_network"], "override.data_network", StatusBarOverride.dataNetworks)
        out.wifiMode = try inList(raw["wifi_mode"], "override.wifi_mode", StatusBarOverride.wifiModes)
        out.cellularMode = try inList(raw["cellular_mode"], "override.cellular_mode", StatusBarOverride.cellularModes)
        out.wifiBars = try bars(raw["wifi_bars"], "override.wifi_bars", 3)
        out.cellularBars = try bars(raw["cellular_bars"], "override.cellular_bars", 4)
        if let value = raw["operator_name"] {
            guard case let .string(text) = value, text.unicodeScalars.count <= 64 else {
                throw EmuError.badParams("override.operator_name must be at most 64 characters.")
            }
            out.operatorName = text
        }
        if let value = raw["battery_state"] {
            out.batteryState = try choice(value, "override.battery_state", BatteryState.self, BatteryState.allCases)
        }
        out.batteryLevel = try percent(raw["battery_level"], "override.battery_level", required: false)
        // A request that names only fields this emulator does not know is valid (the schema ignores them) and
        // changes nothing.
        return (device, .override(out))
    }

    private static func bars(_ value: JSONValue?, _ key: String, _ most: Int) throws -> Int? {
        guard let value else { return nil }
        guard let number = Params.integer(value), (0...most).contains(number) else {
            throw EmuError.badParams("\(key) must be a whole number from 0 to \(most).")
        }
        return number
    }

    static func biometric(_ p: Params) throws -> (device: String, action: BiometricAction) {
        (try device(p), try choice(p.object["action"], "action", BiometricAction.self, BiometricAction.allCases))
    }

    static func clipboardGet(_ p: Params) throws -> String { try device(p) }

    static func clipboardSet(_ p: Params) throws -> (device: String, text: String) {
        let device = try device(p)
        guard case let .string(text)? = p.object["text"] else { throw EmuError.badParams("text must be a string.") }
        guard text.utf8.count <= Clipboard.maxBytes else {
            throw EmuError.badParams("text is \(text.utf8.count) bytes; the most is \(Clipboard.maxBytes).")
        }
        return (device, text)
    }
}
