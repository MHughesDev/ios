import XCTest

@testable import EmulatorCore

/// `ControlSchemas` is a hand-written mirror of the vendored `controls.schema.json`. This runs both over one table of
/// requests, so they cannot drift apart, and over every definition the schema has, so a new method shows up here.
final class ControlSchemasTests: XCTestCase {
    private func schema() throws -> JSONValue {
        try JSONValue.decode(Data(contentsOf: EmuConformance.root.appendingPathComponent("v1/schemas/controls.schema.json")))
    }

    private let device: JSONValue = "phone-1"
    private var big: String { String(repeating: "x", count: 5000) }

    /// (method, params, valid)
    private func cases() -> [(String, JSONValue, Bool)] {
        let d = device
        return [
            ("set_location", ["device": d, "latitude": 51.5, "longitude": -0.12], true),
            ("set_location", ["device": d, "latitude": 51.5, "longitude": -0.12, "altitude": 30, "accuracy": 5], true),
            ("set_location", ["device": d, "latitude": 90, "longitude": 180], true),
            ("set_location", ["device": d, "latitude": 91, "longitude": 0], false),
            ("set_location", ["device": d, "latitude": 0, "longitude": -180.5], false),
            ("set_location", ["device": d, "latitude": 10], false),
            ("set_location", ["device": d, "latitude": "10", "longitude": 0], false),
            ("set_location", ["device": d, "latitude": true, "longitude": 0], false),
            ("set_location", ["device": d, "latitude": 1, "longitude": 2, "accuracy": -1], false),
            ("set_location", ["device": d, "latitude": 1, "longitude": 2, "altitude": "high"], false),
            ("set_location", ["device": d, "latitude": 1, "longitude": 2, "altitude": nil], false),
            ("set_location", ["device": "-bad", "latitude": 1, "longitude": 2], false),
            ("set_location", ["latitude": 1, "longitude": 2], false),
            ("set_location", ["device": d, "latitude": 1, "longitude": 2, "extra": 1], true),
            ("set_appearance", ["device": d, "appearance": "dark"], true),
            ("set_appearance", ["device": d, "appearance": "light"], true),
            ("set_appearance", ["device": d, "appearance": "increased-contrast"], false),
            ("set_appearance", ["device": d, "appearance": "sepia"], false),
            ("set_appearance", ["device": d], false),
            ("set_battery", ["device": d, "level": 42, "state": "discharging"], true),
            ("set_battery", ["device": d, "level": 0, "state": "charging"], true),
            ("set_battery", ["device": d, "level": 100.0, "state": "charged"], true),
            ("set_battery", ["device": d, "level": 101, "state": "charging"], false),
            ("set_battery", ["device": d, "level": -1, "state": "charging"], false),
            ("set_battery", ["device": d, "level": 50.5, "state": "charging"], false),
            ("set_battery", ["device": d, "level": 50, "state": "full"], false),
            ("set_battery", ["device": d, "level": 50], false),
            ("push_notification", ["device": d, "bundle_id": "com.apple.mobilesafari", "payload": ["aps": ["alert": "Hi"]]], true),
            ("push_notification", ["device": d, "bundle_id": "com.apple.mobilesafari", "payload": ["alert": "no aps"]], false),
            ("push_notification", ["device": d, "bundle_id": "com.apple.mobilesafari", "payload": ["aps": 1]], false),
            ("push_notification", ["device": d, "bundle_id": "com.apple.mobilesafari", "payload": "text"], false),
            ("push_notification", ["device": d, "bundle_id": "-com.apple", "payload": ["aps": [:]]], false),
            ("push_notification", ["device": d, "bundle_id": "com apple", "payload": ["aps": [:]]], false),
            ("push_notification", ["device": d, "payload": ["aps": [:]]], false),
            ("set_permission", ["device": d, "bundle_id": "com.example.app", "service": "photos", "action": "grant"], true),
            ("set_permission", ["device": d, "bundle_id": "com.example.app", "service": "all", "action": "reset"], true),
            ("set_permission", ["device": d, "bundle_id": "com.example.app", "service": "contacts-limited", "action": "revoke"], true),
            ("set_permission", ["device": d, "bundle_id": "com.example.app", "service": "camera", "action": "grant"], false),
            ("set_permission", ["device": d, "bundle_id": "com.example.app", "service": "photos", "action": "allow"], false),
            ("set_permission", ["device": d, "bundle_id": "com.example.app", "service": "photos"], false),
            ("set_status_bar", ["device": d, "clear": true], true),
            ("set_status_bar", ["device": d, "clear": false], false),
            ("set_status_bar", ["device": d, "clear": nil], false),
            ("set_status_bar", ["device": d, "clear": true, "override": ["time": "9:41"]], false),
            ("set_status_bar", ["device": d], false),
            ("set_status_bar", ["device": d, "override": [:]], false),
            ("set_status_bar", ["device": d, "override": "x"], false),
            ("set_status_bar", ["device": d, "override": ["time": "9:41", "battery_level": 100, "cellular_bars": 4]], true),
            ("set_status_bar", ["device": d, "override": ["unknown_field": 1]], true),
            ("set_status_bar", ["device": d, "override": ["time": ""]], false),
            ("set_status_bar", ["device": d, "override": ["time": .string(String(repeating: "t", count: 65))]], false),
            ("set_status_bar", ["device": d, "override": ["data_network": "5g+"]], true),
            ("set_status_bar", ["device": d, "override": ["data_network": "6g"]], false),
            ("set_status_bar", ["device": d, "override": ["wifi_mode": "failed", "wifi_bars": 3]], true),
            ("set_status_bar", ["device": d, "override": ["wifi_bars": 4]], false),
            ("set_status_bar", ["device": d, "override": ["cellular_mode": "notSupported"]], true),
            ("set_status_bar", ["device": d, "override": ["cellular_mode": "off"]], false),
            ("set_status_bar", ["device": d, "override": ["cellular_bars": 5]], false),
            ("set_status_bar", ["device": d, "override": ["operator_name": ""]], true),
            ("set_status_bar", ["device": d, "override": ["operator_name": .string(String(repeating: "o", count: 65))]], false),
            ("set_status_bar", ["device": d, "override": ["battery_state": "charged", "battery_level": 99]], true),
            ("set_status_bar", ["device": d, "override": ["battery_state": "full"]], false),
            ("set_status_bar", ["device": d, "override": ["battery_level": 120]], false),
            ("set_appearance", ["device": d, "appearance": "dark", "increased_contrast": true], true),
            ("set_appearance", ["device": d, "appearance": "light", "increased_contrast": false], true),
            ("set_appearance", ["device": d, "appearance": "dark", "increased_contrast": "yes"], false),
            ("set_appearance", ["device": d, "appearance": "dark", "increased_contrast": 1], false),
            ("open_url", ["device": d, "url": "https://example.com/a?b=c"], true),
            ("open_url", ["device": d, "url": "myapp:open"], true),
            ("open_url", ["device": d, "url": "example.com"], false),
            ("open_url", ["device": d, "url": "/path/only"], false),
            ("open_url", ["device": d, "url": ""], false),
            ("open_url", ["device": d, "url": "https://a b"], false),
            ("open_url", ["device": d, "url": 5], false),
            ("open_url", ["device": d], false),
            ("set_location_route", ["device": d, "points": [["lat": 1, "lon": 2], ["lat": 3, "lon": 4]], "speed": "walk"], true),
            ("set_location_route", ["device": d, "points": [["lat": 1, "lon": 2], ["lat": 3, "lon": 4]], "speed": "freeway"], true),
            ("set_location_route", ["device": d, "points": [["lat": 1, "lon": 2]], "speed": "walk"], false),
            ("set_location_route", ["device": d, "points": [], "speed": "walk"], false),
            ("set_location_route", ["device": d, "points": [["lat": 1, "lon": 2], ["lat": 3, "lon": 4]], "speed": "fly"], false),
            ("set_location_route", ["device": d, "points": [["lat": 1, "lon": 2], ["lat": 3, "lon": 4]]], false),
            ("set_location_route", ["device": d, "points": [["lat": 91, "lon": 2], ["lat": 3, "lon": 4]], "speed": "run"], false),
            ("set_location_route", ["device": d, "points": [["lat": 1, "lon": 181], ["lat": 3, "lon": 4]], "speed": "run"], false),
            ("set_location_route", ["device": d, "points": [["lat": 1], ["lat": 3, "lon": 4]], "speed": "run"], false),
            ("set_orientation", ["device": d, "orientation": "portrait"], true),
            ("set_orientation", ["device": d, "orientation": "landscape_left"], true),
            ("set_orientation", ["device": d, "orientation": "landscape_right"], true),
            ("set_orientation", ["device": d, "orientation": "portrait_upside_down"], true),
            ("set_orientation", ["device": d, "orientation": "sideways"], false),
            ("set_orientation", ["device": d], false),
            ("biometric", ["device": d, "action": "enroll"], true),
            ("biometric", ["device": d, "action": "unenroll"], true),
            ("biometric", ["device": d, "action": "match"], true),
            ("biometric", ["device": d, "action": "nonmatch"], true),
            ("biometric", ["device": d, "action": "smile"], false),
            ("biometric", ["device": d], false),
            ("clipboard_get", ["device": d], true),
            ("clipboard_get", [:], false),
            ("clipboard_set", ["device": d, "text": "hello"], true),
            ("clipboard_set", ["device": d, "text": ""], true),
            ("clipboard_set", ["device": d, "text": 5], false),
            ("clipboard_set", ["device": d], false),
        ]
    }

    /// What `prepare` does with the request before any device is looked at.
    private func productionAccepts(_ method: String, _ params: JSONValue) -> Bool {
        guard case let .object(object) = params else { return false }
        let p = Params(object)
        do {
            switch method {
            case "set_location": _ = try ControlSchemas.setLocation(p)
            case "set_appearance": _ = try ControlSchemas.setAppearance(p)
            case "set_battery": _ = try ControlSchemas.setBattery(p)
            case "push_notification": _ = try ControlSchemas.pushNotification(p)
            case "set_permission": _ = try ControlSchemas.setPermission(p)
            case "set_status_bar": _ = try ControlSchemas.setStatusBar(p)
            case "open_url": _ = try ControlSchemas.openURL(p)
            case "set_location_route": _ = try ControlSchemas.setLocationRoute(p)
            case "set_orientation": _ = try ControlSchemas.setOrientation(p)
            case "biometric": _ = try ControlSchemas.biometric(p)
            case "clipboard_get": _ = try ControlSchemas.clipboardGet(p)
            case "clipboard_set": _ = try ControlSchemas.clipboardSet(p)
            default: XCTFail("no check for \(method)")
            }
            return true
        } catch let error as EmuError {
            XCTAssertEqual(error.code, "bad_params", "\(method): \(error)")
            return false
        } catch {
            XCTFail("\(error)")
            return false
        }
    }

    func testTheCheckAndTheVendoredSchemaAgreeOnEveryRequest() throws {
        let root = try schema()
        for (method, params, expected) in cases() {
            var document = root.objectValue!
            document["$ref"] = .string("#/$defs/\(method)")
            let errors = SchemaValidator(root: .object(document)).validate(params)
            XCTAssertEqual(errors.isEmpty, expected, "the vendored schema on \(method) \(params): \(errors)")
            XCTAssertEqual(productionAccepts(method, params), expected, "ControlSchemas on \(method) \(params.encoded().count) bytes")
        }
    }

    func testThePayloadAndTextLimitsTheSchemaCannotSay() throws {
        let aps: JSONValue = ["aps": ["alert": .string(big)]]
        XCTAssertFalse(productionAccepts("push_notification", ["device": device, "bundle_id": "com.apple.x", "payload": aps]))
        let text = String(repeating: "é", count: Clipboard.maxBytes / 2 + 1)
        XCTAssertFalse(productionAccepts("clipboard_set", ["device": device, "text": .string(text)]))
        let atLimit = String(repeating: "é", count: Clipboard.maxBytes / 2)
        XCTAssertTrue(productionAccepts("clipboard_set", ["device": device, "text": .string(atLimit)]))
    }

    func testEveryDefinitionInTheSchemaIsEitherServedOrKnownUnserved() throws {
        let defs = try XCTUnwrap(try schema()["$defs"]?.objectValue)
        let methods = Set(defs.keys).subtracting(["device", "bundle_id", "percent"])
        let served = Set(EmulatorControlProtocol.capabilities).intersection(methods)
        let unserved = methods.subtracting(served)
        XCTAssertEqual(unserved, ["set_network"], "a definition appeared that this emulator neither serves nor declares unsupported")
    }
}
