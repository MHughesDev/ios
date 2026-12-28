import XCTest

@testable import EmulatorCore

/// Every extended control through `DeviceManager` and `RealSimulatorBackend`, run against the scripted fake `xcrun`:
/// the `simctl` arguments each one produces, and what the fake kept.
final class ExtendedControlsBackendTests: XCTestCase {
    private struct Lab {
        let fake: FakeXcrun
        let manager: DeviceManager
        let backend: RealSimulatorBackend
        let id: UUID
        let udid: String

        func extra(_ what: String) -> String? {
            try? String(contentsOf: fake.directory.appendingPathComponent("extra/\(udid).\(what)"), encoding: .utf8)
        }

        /// The `simctl` calls of one command, after the `--set <path>` pair, without the trailing tab artefact.
        func calls(_ command: String) -> [[String]] {
            fake.calls.filter { $0.count > 3 && $0[0] == "simctl" && $0[3] == command }.map { Array($0.dropFirst(4)) }
        }
    }

    private func lab(running: Bool = true, model: DeviceModel? = nil, installed: [String] = ["com.example.app"]) async throws -> Lab {
        let fake = try FakeXcrun()
        try fake.set("installed_apps", installed.joined(separator: "\n"))
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let backend = RealSimulatorBackend(paths: paths, xcrun: fake.executable, bootTimeout: 20)
        let manager = DeviceManager(
            store: DeviceStore(directory: paths.devices), backend: backend, readiness: ReadinessPolicy(timeout: 3, pollInterval: 0.02))
        var spec = Fixtures.spec
        if let model { spec.model = model }
        var record = try await manager.create(name: "Phone", spec: spec)
        if running { record = try await manager.start(record.id) }
        return Lab(fake: fake, manager: manager, backend: backend, id: record.id, udid: try XCTUnwrap(record.simulatorUDID))
    }

    // MARK: Location

    func testLocationSetRouteAndClear() async throws {
        let lab = try await lab()
        try await lab.manager.setLocation(lab.id, Coordinate(latitude: 51.5072, longitude: -0.1276))
        XCTAssertEqual(lab.calls("location"), [[lab.udid, "set", "51.5072,-0.1276"]])
        XCTAssertEqual(lab.extra("location"), "51.5072,-0.1276\n")

        let route = Route(waypoints: [
            Coordinate(latitude: 51.5, longitude: -0.1), Coordinate(latitude: -33.86, longitude: 151.2),
        ], speed: 13.9)
        try await lab.manager.playRoute(lab.id, route)
        XCTAssertEqual(lab.calls("location").last, [lab.udid, "start", "--speed=13.9", "51.5,-0.1", "-33.86,151.2"])
        XCTAssertEqual(lab.extra("route"), "--speed=13.9 51.5,-0.1 -33.86,151.2\n")

        try await lab.manager.clearLocation(lab.id)
        XCTAssertEqual(lab.calls("location").last, [lab.udid, "clear"])
        XCTAssertNil(lab.extra("route"))
    }

    func testBadLocationsNeverReachSimctl() async throws {
        let lab = try await lab()
        do { try await lab.manager.setLocation(lab.id, Coordinate(latitude: 95, longitude: 0)); XCTFail() } catch is BackendError {}
        do { try await lab.manager.playRoute(lab.id, Route(waypoints: [Coordinate(latitude: 1, longitude: 1)], speed: 3)); XCTFail() }
        catch is BackendError {}
        XCTAssertEqual(lab.calls("location"), [])
    }

    func testALongRouteIsCutToTheMostSimctlGets() async throws {
        let lab = try await lab()
        let points = (0..<1200).map { Coordinate(latitude: Double($0 % 80), longitude: Double($0 % 170)) }
        try await lab.manager.playRoute(lab.id, Route(waypoints: points, speed: 20))
        let args = try XCTUnwrap(lab.calls("location").last)
        XCTAssertEqual(args.count, 3 + Route.maxWaypoints)
    }

    // MARK: Appearance

    func testAppearanceAndIncreasedContrast() async throws {
        let lab = try await lab()
        try await lab.manager.setAppearance(lab.id, .dark)
        try await lab.manager.setIncreasedContrast(lab.id, true)
        XCTAssertEqual(lab.calls("ui"), [[lab.udid, "appearance", "dark"], [lab.udid, "increase_contrast", "enabled"]])
        XCTAssertEqual(lab.extra("appearance"), "dark\n")
        try await lab.manager.setAppearance(lab.id, .light)
        try await lab.manager.setIncreasedContrast(lab.id, false)
        XCTAssertEqual(lab.extra("appearance"), "light\n")
        XCTAssertEqual(lab.extra("contrast"), "disabled\n")
    }

    // MARK: Status bar and battery

    func testStatusBarOverrideBatteryAndClear() async throws {
        let lab = try await lab()
        try await lab.manager.overrideStatusBar(lab.id, StatusBarOverride(time: "9:41", cellularBars: 4))
        try await lab.manager.setBattery(lab.id, level: 20, state: .discharging)
        XCTAssertEqual(lab.calls("status_bar"), [
            [lab.udid, "override", "--time", "9:41", "--cellularBars", "4"],
            [lab.udid, "override", "--batteryState", "discharging", "--batteryLevel", "20"],
        ])
        try await lab.manager.clearStatusBar(lab.id)
        XCTAssertEqual(lab.calls("status_bar").last, [lab.udid, "clear"])
        XCTAssertNil(lab.extra("status-bar"))
    }

    func testAnEmptyOrInvalidStatusBarOverrideNeverReachesSimctl() async throws {
        let lab = try await lab()
        do { try await lab.manager.overrideStatusBar(lab.id, StatusBarOverride(wifiBars: 9)); XCTFail() } catch is BackendError {}
        do { try await lab.backend.overrideStatusBar(udid: lab.udid, StatusBarOverride()); XCTFail() } catch is BackendError {}
        XCTAssertEqual(lab.calls("status_bar"), [])
    }

    // MARK: Push and privacy

    func testPushWritesThePayloadToAPrivateFileAndRemovesIt() async throws {
        let lab = try await lab()
        try await lab.manager.pushNotification(lab.id, bundleID: "com.example.app", payload: Data(PushPayload.sample.utf8))
        let call = try XCTUnwrap(lab.calls("push").last)
        XCTAssertEqual(Array(call.prefix(2)), [lab.udid, "com.example.app"])
        let file = try XCTUnwrap(call.last)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file), "the temporary payload file is removed")
        let kept = try XCTUnwrap(lab.extra("push.com.example.app.json"))
        XCTAssertTrue(kept.contains("\"aps\""))
        XCTAssertTrue(kept.contains("A push notification"))
    }

    func testPushAndPrivacyForAnAppThatIsNotInstalledFail() async throws {
        let lab = try await lab()
        do {
            try await lab.manager.pushNotification(lab.id, bundleID: "com.example.missing", payload: Data("{\"aps\":{}}".utf8))
            XCTFail()
        } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("not installed"), "\(error)")
        }
        do {
            try await lab.manager.setPermission(lab.id, bundleID: "com.example.missing", service: .photos, action: .grant)
            XCTFail()
        } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("not installed"), "\(error)")
        }
        XCTAssertEqual(lab.calls("push"), [])
        XCTAssertEqual(lab.calls("privacy"), [])
    }

    func testPrivacyGrantRevokeAndReset() async throws {
        let lab = try await lab()
        for (service, action) in [(PrivacyService.photos, PrivacyAction.grant), (.locationAlways, .revoke), (.all, .reset)] {
            try await lab.manager.setPermission(lab.id, bundleID: "com.example.app", service: service, action: action)
        }
        XCTAssertEqual(lab.calls("privacy"), [
            [lab.udid, "grant", "photos", "com.example.app"], [lab.udid, "revoke", "location-always", "com.example.app"],
            [lab.udid, "reset", "all", "com.example.app"],
        ])
        // System apps count as installed.
        try await lab.manager.setPermission(lab.id, bundleID: "com.apple.mobilesafari", service: .location, action: .grant)
    }

    func testABundleIdentifierThatLooksLikeAnOptionIsRefused() async throws {
        let lab = try await lab()
        do { try await lab.manager.setPermission(lab.id, bundleID: "--all", service: .photos, action: .grant); XCTFail() }
        catch is BackendError {}
        XCTAssertEqual(lab.calls("privacy"), [])
    }

    // MARK: Open URL

    func testOpenURL() async throws {
        let lab = try await lab()
        try await lab.manager.openURL(lab.id, "https://example.com/path?q=1")
        XCTAssertEqual(lab.calls("openurl"), [[lab.udid, "https://example.com/path?q=1"]])
        do { try await lab.manager.openURL(lab.id, "--help"); XCTFail() } catch is BackendError {}
        XCTAssertEqual(lab.calls("openurl").count, 1)
    }

    // MARK: Clipboard

    func testClipboardGoesInBothDirections() async throws {
        let lab = try await lab()
        let empty = try await lab.manager.pasteboardText(lab.id)
        XCTAssertNil(empty)
        try await lab.manager.pasteboard(lab.id, text: "héllo, clipboard\nsecond line")
        XCTAssertEqual(lab.extra("pasteboard"), "héllo, clipboard\nsecond line")
        let text = try await lab.manager.pasteboardText(lab.id)
        XCTAssertEqual(text, "héllo, clipboard\nsecond line")
        XCTAssertEqual(lab.calls("pbcopy"), [[lab.udid]])
        XCTAssertEqual(lab.calls("pbpaste"), [[lab.udid], [lab.udid]])
    }

    func testClipboardSizeIsInUTF8BytesAndReadsAreNeverTruncated() async throws {
        let lab = try await lab()
        let limit = String(repeating: "é", count: Clipboard.maxBytes / 2)
        try await lab.manager.pasteboard(lab.id, text: limit)
        let copied = try await lab.manager.pasteboardText(lab.id)
        XCTAssertEqual(copied?.utf8.count, Clipboard.maxBytes)
        do {
            try await lab.manager.pasteboard(lab.id, text: limit + "x")
            XCTFail("oversized clipboard write succeeded")
        } catch let error as BackendError {
            XCTAssertEqual(error, .failed("Clipboard text exceeds 1 MiB."))
        }
        XCTAssertEqual(lab.calls("pbcopy").count, 1)
        let path = lab.fake.directory.appendingPathComponent("extra/\(lab.udid).pasteboard")
        for data in [Data(repeating: 65, count: Clipboard.maxBytes * 2), Data([0xff])] {
            try data.write(to: path)
            do {
                _ = try await lab.manager.pasteboardText(lab.id)
                XCTFail("invalid clipboard read succeeded")
            } catch is BackendError {}
        }
    }

    func testClipboardFailuresDoNotReflectProcessOutput() {
        let result = CommandResult(exitCode: 1, stdout: Data("partial read".utf8), stderr: Data("private".utf8))
        for command in ["pbpaste", "pbcopy"] {
            XCTAssertEqual(Simctl.error(for: result, command: command, udid: nil),
                           .failed("simctl \(command) failed (exit 1)."))
        }
    }

    func testClipboardResponseMustFitAfterJSONEscaping() throws {
        let value = String(repeating: "\u{0001}", count: Clipboard.maxBytes)
        let line = ControlConnection.responseLine(["id": 42, "result": ["text": .string(value)]])
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])
        XCTAssertEqual(reply["id"] as? Int, 42)
        XCTAssertNil(reply["result"])
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? String, "failed")
    }

    // MARK: Biometrics

    func testBiometricsOnAFaceIDModel() async throws {
        let lab = try await lab()
        for action in BiometricAction.allCases { try await lab.manager.biometric(lab.id, action) }
        let spawns = lab.calls("spawn").filter { $0.count > 1 && $0[1] == "notifyutil" }.map { Array($0.dropFirst(2)) }
        XCTAssertEqual(spawns, [
            ["-s", "com.apple.BiometricKit.enrollmentChanged", "1"], ["-p", "com.apple.BiometricKit.enrollmentChanged"],
            ["-s", "com.apple.BiometricKit.enrollmentChanged", "0"], ["-p", "com.apple.BiometricKit.enrollmentChanged"],
            ["-p", "com.apple.BiometricKit_Sim.pearl.match"], ["-p", "com.apple.BiometricKit_Sim.pearl.nomatch"],
        ])
        XCTAssertEqual(lab.extra("notify-state"), "com.apple.BiometricKit.enrollmentChanged=1\ncom.apple.BiometricKit.enrollmentChanged=0\n")
        let kind = try await lab.manager.biometricKind(lab.id)
        XCTAssertEqual(kind, .faceID)
    }

    func testBiometricsOnATouchIDModel() async throws {
        let se = DeviceModel(identifier: ModelProfile.typePrefix + "iPhone-SE-3rd-generation", name: "iPhone SE", family: .phone)
        let lab = try await lab(model: se)
        try await lab.manager.biometric(lab.id, .match)
        XCTAssertEqual(lab.extra("notify-posted"), "com.apple.BiometricKit_Sim.fingerTouch.match\n")
    }

    func testABiometricFailureIsReported() async throws {
        let lab = try await lab()
        try lab.fake.set("fail_notifyutil", "notifyutil: no such domain")
        do { try await lab.manager.biometric(lab.id, .enroll); XCTFail() } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("failed"), "\(error)")
        }
    }

    // MARK: State

    func testControlsNeedARunningDevice() async throws {
        let lab = try await lab(running: false)
        do { try await lab.manager.setAppearance(lab.id, .dark); XCTFail() } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("not running"), "\(error)")
        }
        do { _ = try await lab.manager.pasteboardText(lab.id); XCTFail() } catch is BackendError {}
        XCTAssertEqual(lab.calls("ui"), [])
    }

    func testTheBackendAlsoRefusesAControlOnAShutdownSimulator() async throws {
        let lab = try await lab()
        _ = try await lab.manager.stop(lab.id)
        do { try await lab.backend.setAppearance(udid: lab.udid, .dark); XCTFail() } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("simctl ui failed"), "\(error)")
        }
    }

    func testNothingOpensSimulatorApp() async throws {
        let lab = try await lab()
        try await lab.manager.setLocation(lab.id, Coordinate(latitude: 1, longitude: 2))
        try await lab.manager.openURL(lab.id, "https://example.com")
        let tools = Set(lab.fake.calls.compactMap(\.first))
        XCTAssertTrue(tools.isSubset(of: ["simctl", "xcodebuild"]), "\(tools)")
        XCTAssertEqual(lab.fake.setPathsSeen.count, 1)
    }

    // MARK: Motion, orientation and multi-touch (the gaps IOS-E4 found)

    func testShakePostsTheSimulatorNotification() async throws {
        let lab = try await lab()
        try await lab.manager.shake(lab.id)
        XCTAssertEqual(lab.extra("notify-posted"), "com.apple.UIKit.SimulatorShake\n")
        XCTAssertEqual(lab.calls("spawn").last, [lab.udid, "notifyutil", "-p", "com.apple.UIKit.SimulatorShake"])
    }

    func testOrientationAndMultiTouchAreUnsupportedWithoutABridgeCallAndPassThroughWithOne() async throws {
        // The bridge as it is today: one finger, no orientation. A clear "unsupported" error, not a crash.
        let plain = FakeIO()
        let fake = try FakeXcrun()
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let backend = RealSimulatorBackend(paths: paths, xcrun: fake.executable, io: plain, bootTimeout: 20)
        let manager = DeviceManager(
            store: DeviceStore(directory: paths.devices), backend: backend, readiness: ReadinessPolicy(timeout: 3, pollInterval: 0.02))
        let record = try await manager.start(try await manager.create(name: "Phone", spec: Fixtures.spec).id)
        do { try await manager.setOrientation(record.id, .landscapeRight); XCTFail() } catch let error as BackendError {
            XCTAssertEqual(error, .unavailable(DeviceGaps.orientation))
            XCTAssertTrue(error.description.contains("Rotation is unsupported"))
        }
        do {
            try await manager.multiTouch(record.id, phase: .down, points: [PhonePoint(x: 0.4, y: 0.5), PhonePoint(x: 0.6, y: 0.5)])
            XCTFail()
        } catch let error as BackendError {
            XCTAssertEqual(error, .unavailable(DeviceGaps.multiTouch))
        }
        // A bridge that has the calls (a future Xcode, or a better bridge) is used, points clamped.
        let capable = FakeIO()
        capable.supportsOrientationAndMultiTouch = true
        let backend2 = RealSimulatorBackend(paths: paths, xcrun: fake.executable, io: capable, bootTimeout: 20)
        let udid = try XCTUnwrap(record.simulatorUDID)
        try await backend2.setOrientation(udid: udid, .landscapeLeft)
        try await backend2.multiTouch(udid: udid, phase: .move, points: [PhonePoint(x: -1, y: 0.5), PhonePoint(x: 2, y: 0.5)])
        XCTAssertEqual(capable.events.filter { !$0.hasPrefix("open") }, ["orientation 3", "touches move 0.0,0.5 1.0,0.5"])
    }
}
