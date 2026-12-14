import XCTest

@testable import EmulatorCore

/// The extended controls over `devicelab-emu/1` beyond the vendored vectors: what is declared, what reaches the backend,
/// the answers the vectors do not pin (null clipboard, unknown status bar fields), and `set_network`'s `unsupported`.
final class ExtendedControlsProtocolTests: XCTestCase {
    private func start(_ backend: FakeEmulatorBackend) async throws -> EmulatorControlServer {
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        let manager = DeviceManager(store: store, backend: backend, readiness: ReadinessPolicy(timeout: 5, pollInterval: 0.01))
        let server = EmulatorControlServer(manager: manager, configuration: .init(token: ConformanceTests.token))
        try await server.start()
        return server
    }

    /// The steps that leave a device running, as the vectors do them.
    private let makeRunning: [JSONValue] = [
        ["send": ["request": ["id": 1, "method": "create", "params": ["device": "{{device}}", "spec": ["$var": "spec"], "guest_token": "{{guest_token}}"]]],
         "expect": [
            ["response": ["id": 1, "result": ["device": ["id": "{{device}}", "state": "creating"]]]],
            ["event": ["event": "state", "data": ["device": "{{device}}", "state": "stopped", "previous": "creating"]]],
         ]],
        ["send": ["request": ["id": 2, "method": "start", "params": ["device": "{{device}}"]]],
         "expect": [
            ["response": ["id": 2, "result": ["state": "starting", "applied": ["$type": "object"]]]],
            ["event": ["event": "state", "data": ["device": "{{device}}", "state": "running", "previous": "starting"]]],
         ]],
    ]

    private func play(_ name: String, running: Bool = true, _ steps: [JSONValue], on server: EmulatorControlServer) throws {
        let vector = EmuConformance.Vector(
            version: "v1", area: "extended-controls",
            data: ["name": .string(name), "steps": .array((running ? makeRunning : []) + steps)])
        try EmuConformance.run(vector, target: .init(port: server.port, token: ConformanceTests.token))
    }

    private func call(_ id: Int, _ method: String, _ params: [String: JSONValue], result: JSONValue? = nil, error: String? = nil) -> JSONValue {
        var params = params
        params["device"] = "{{device}}"
        let response: JSONValue = error.map { ["id": .int(id), "error": ["code": .string($0), "message": ["$type": "string"]]] }
            ?? ["id": .int(id), "result": result ?? ["$eq": [:]]]
        return ["send": ["request": ["id": .int(id), "method": .string(method), "params": .object(params)]], "expect": [["response": response]]]
    }

    func testHelloDeclaresExactlyTheControlsThatWork() async throws {
        let server = try await start(FakeEmulatorBackend())
        defer { server.close() }
        let hello = try EmuConformance.probeHello(.init(port: server.port, token: ConformanceTests.token))
        let capabilities = Set((hello["capabilities"]?.arrayValue ?? []).compactMap(\.stringValue))
        XCTAssertEqual(capabilities, [
            "set_location", "set_appearance", "set_battery", "push_notification", "set_permission", "set_status_bar", "biometric",
            "clipboard_get", "clipboard_set", "input_touch", "input_key", "input_text", "input_button",
            "open_url", "set_location_route", "set_orientation", "increased_contrast",
        ])
        XCTAssertFalse(capabilities.contains("set_network"))
    }

    func testSetNetworkIsUnsupportedNotUnknown() async throws {
        let server = try await start(FakeEmulatorBackend())
        defer { server.close() }
        try play("set-network-unsupported", [
            call(3, "set_network", ["preset": "3g"], error: "unsupported"),
            call(4, "set_network", ["preset": "6g"], error: "unsupported"),  // unsupported comes before the params
        ], on: server)
    }

    func testEachControlReachesTheBackend() async throws {
        let backend = FakeEmulatorBackend()
        let server = try await start(backend)
        defer { server.close() }
        try play("controls-reach-backend", [
            call(3, "set_location", ["latitude": 51.5072, "longitude": -0.1276, "altitude": 11, "accuracy": 5]),
            call(4, "set_appearance", ["appearance": "dark"]),
            call(5, "set_battery", ["level": 42, "state": "charging"]),
            call(6, "set_status_bar", ["override": ["time": "9:41", "wifi_bars": 3, "data_network": "5g"]]),
            call(7, "set_status_bar", ["clear": true]),
            call(8, "set_permission", ["bundle_id": "com.apple.mobilesafari", "service": "photos", "action": "revoke"]),
            call(9, "push_notification", ["bundle_id": "com.apple.mobilesafari", "payload": ["aps": ["alert": "Hi"]]]),
            call(10, "biometric", ["action": "match"]),
            call(11, "biometric", ["action": "nonmatch"]),
        ], on: server)
        let calls = await backend.calls.compactMap { call -> String? in
            if case let .control(text) = call { return text }
            return nil
        }
        XCTAssertEqual(calls, [
            "location 51.5072,-0.1276",
            "appearance dark",
            "status_bar --batteryState charging --batteryLevel 42",
            "status_bar --time 9:41 --dataNetwork 5g --wifiBars 3",
            "status_bar clear",
            "privacy revoke photos com.apple.mobilesafari",
            "push com.apple.mobilesafari {\"aps\":{\"alert\":\"Hi\"}}",
            "biometric face_id match",
            "biometric face_id nonmatch",
        ])
    }

    func testRevision11ControlsReachTheBackendAndShakeIsAButton() async throws {
        let backend = FakeEmulatorBackend()
        let server = try await start(backend)
        defer { server.close() }
        try play("revision-1-1", [
            call(3, "open_url", ["url": "https://example.com"]),
            call(4, "set_location_route", ["points": [["lat": 1, "lon": 2], ["lat": 3, "lon": 4], ["lat": 5, "lon": 6]], "speed": "drive"]),
            call(5, "set_appearance", ["appearance": "dark", "increased_contrast": true]),
            call(6, "input_button", ["name": "shake"]),
            call(7, "input_button", ["name": "shake", "action": "up"]),
            call(8, "input_button", ["name": "home"]),
        ], on: server)
        let controls = await backend.calls.compactMap { call -> String? in
            if case let .control(text) = call { return text }
            return nil
        }
        XCTAssertEqual(controls, [
            "openurl https://example.com", "route 3 15.0", "appearance dark", "contrast true", "shake",
        ])
    }

    func testSetOrientationIsUnsupportedWhereTheBridgeCannotTurn() async throws {
        let server = try await start(FakeEmulatorBackend())
        defer { server.close() }
        try play("orientation-unsupported", [
            call(3, "set_orientation", ["orientation": "landscape_left"], error: "unsupported"),
            call(4, "set_orientation", ["orientation": "sideways"], error: "bad_params"),
        ], on: server)
    }

    func testOrientationNamesMapOntoThePhoneWindowsOrientations() {
        for name in ["portrait", "landscape_left", "landscape_right", "portrait_upside_down"] {
            XCTAssertEqual(PhoneOrientation(protocolName: name)?.protocolName, name)
        }
        XCTAssertEqual(PhoneOrientation(protocolName: "landscape_left"), .landscapeLeft)
        XCTAssertNil(PhoneOrientation(protocolName: "sideways"))
    }

    func testClipboardIsNullUntilSetAndRoundTripsTextAsIs() async throws {
        let server = try await start(FakeEmulatorBackend())
        defer { server.close() }
        let text = "line one\nline two \u{1F600} \"quoted\" \\ tab\t"
        try play("clipboard", [
            call(3, "clipboard_get", [:], result: ["text": .null]),
            call(4, "clipboard_set", ["text": .string(text)]),
            call(5, "clipboard_get", [:], result: ["text": .string(text)]),
        ], on: server)
    }

    func testAStatusBarOverrideOfUnknownFieldsIsAcceptedAndChangesNothing() async throws {
        let backend = FakeEmulatorBackend()
        let server = try await start(backend)
        defer { server.close() }
        try play("status-bar-unknown-fields", [call(3, "set_status_bar", ["override": ["brightness": 3]])], on: server)
        let controls = await backend.calls.filter { if case .control = $0 { return true } else { return false } }
        XCTAssertEqual(controls, [])
    }

    func testTooMuchClipboardTextIsBadParamsBeforeTheDevice() async throws {
        let server = try await start(FakeEmulatorBackend())
        defer { server.close() }
        let big = String(repeating: "a", count: Clipboard.maxBytes + 1)
        try play("clipboard-too-big", running: false, [
            ["send": ["request": ["id": 3, "method": "clipboard_set", "params": ["device": "nobody", "text": .string(big)]]],
             "expect": [["response": ["id": 3, "error": ["code": "bad_params", "message": ["$type": "string"]]]]]],
        ], on: server)
    }

    func testEveryControlNeedsARunningDeviceAndAKnownOne() async throws {
        let server = try await start(FakeEmulatorBackend())
        defer { server.close() }
        let all: [(String, [String: JSONValue])] = [
            ("set_location", ["latitude": 1, "longitude": 2]), ("set_appearance", ["appearance": "light"]),
            ("set_battery", ["level": 1, "state": "charged"]), ("set_status_bar", ["clear": true]), ("biometric", ["action": "enroll"]),
            ("push_notification", ["bundle_id": "com.apple.x", "payload": ["aps": [:]]]),
            ("set_permission", ["bundle_id": "com.apple.x", "service": "all", "action": "reset"]),
            ("clipboard_get", [:]), ("clipboard_set", ["text": "x"]),
            ("open_url", ["url": "https://example.com"]),
            ("set_location_route", ["points": [["lat": 1, "lon": 2], ["lat": 3, "lon": 4]], "speed": "walk"]),
            ("set_orientation", ["orientation": "portrait"]),
        ]
        // Created but not started: invalid_state for each.
        let create = makeRunning[0]
        let stopped = all.enumerated().map { index, entry in
            call(10 + index, entry.0, entry.1, error: "invalid_state")
        }
        let vector = EmuConformance.Vector(
            version: "v1", area: "extended-controls", data: ["name": "controls-stopped", "steps": .array([create] + stopped)])
        try EmuConformance.run(vector, target: .init(port: server.port, token: ConformanceTests.token))
        // Never created: not_found for each.
        let unknown = all.enumerated().map { index, entry -> JSONValue in
            var params = entry.1
            params["device"] = "{{missing_device}}"
            return ["send": ["request": ["id": .int(30 + index), "method": .string(entry.0), "params": .object(params)]],
                    "expect": [["response": ["id": .int(30 + index), "error": ["code": "not_found", "message": ["$type": "string"]]]]]]
        }
        try play("controls-unknown", running: false, unknown, on: server)
    }
}
