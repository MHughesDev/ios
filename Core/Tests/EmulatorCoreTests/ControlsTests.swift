import XCTest

@testable import EmulatorCore

/// The extended controls' pure parts: values, parsing and the arguments they become.
final class ControlsTests: XCTestCase {
    // MARK: Location

    func testCoordinatesPrintWithoutExponentOrTrailingZeros() {
        XCTAssertEqual(Coordinate(latitude: 51.5072, longitude: -0.1276).simctlText, "51.5072,-0.1276")
        XCTAssertEqual(Coordinate(latitude: 0, longitude: 0).simctlText, "0,0")
        XCTAssertEqual(Coordinate(latitude: -33.0, longitude: 151.123456789).simctlText, "-33,151.1234568")
        XCTAssertEqual(Coordinate(latitude: 0.00000001, longitude: -0.00000001).simctlText, "0,0")
        XCTAssertFalse(Coordinate(latitude: 91, longitude: 0).isValid)
        XCTAssertFalse(Coordinate(latitude: 0, longitude: .nan).isValid)
    }

    func testARouteNeedsTwoPointsAndASensibleSpeed() throws {
        let a = Coordinate(latitude: 1, longitude: 2), b = Coordinate(latitude: 3, longitude: 4)
        XCTAssertNoThrow(try Route(waypoints: [a, b], speed: 5).validate())
        XCTAssertThrowsError(try Route(waypoints: [a], speed: 5).validate())
        XCTAssertThrowsError(try Route(waypoints: [a, b], speed: 0).validate())
        XCTAssertThrowsError(try Route(waypoints: [a, b], speed: 5000).validate())
        XCTAssertThrowsError(try Route(waypoints: [a, Coordinate(latitude: 99, longitude: 0)], speed: 5).validate())
    }

    func testALongRouteIsDownsampledKeepingBothEnds() {
        let points = (0..<2000).map { Coordinate(latitude: Double($0) / 100, longitude: 0) }
        let sampled = Route(waypoints: points, speed: 5).downsampled()
        XCTAssertEqual(sampled.waypoints.count, Route.maxWaypoints)
        XCTAssertEqual(sampled.waypoints.first, points.first)
        XCTAssertEqual(sampled.waypoints.last, points.last)
        let short = Route(waypoints: Array(points.prefix(10)), speed: 5)
        XCTAssertEqual(short.downsampled(), short)
    }

    func testGPXTrackPointsComeFirstThenRoutePointsThenWaypoints() throws {
        let gpx = """
            <?xml version="1.0"?>
            <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
              <wpt lat="1" lon="1"><name>w</name></wpt>
              <rte><rtept lat="2" lon="2"/></rte>
              <trk><trkseg>
                <trkpt lat="51.5" lon="-0.12"><ele>10</ele></trkpt>
                <trkpt lat="51.6" lon="-0.13"/>
                <trkpt lat="999" lon="0"/>
              </trkseg></trk>
            </gpx>
            """
        XCTAssertEqual(try RouteFile.parseGPX(Data(gpx.utf8)), [
            Coordinate(latitude: 51.5, longitude: -0.12), Coordinate(latitude: 51.6, longitude: -0.13),
        ])
        let routeOnly = "<gpx><rte><rtept lat=\"2\" lon=\"3\"/></rte><wpt lat=\"1\" lon=\"1\"/></gpx>"
        XCTAssertEqual(try RouteFile.parseGPX(Data(routeOnly.utf8)), [Coordinate(latitude: 2, longitude: 3)])
        let waypointsOnly = "<gpx><wpt lat=\"1\" lon=\"1\"/><wpt lat=\"-2.5\" lon=\"7\"/></gpx>"
        XCTAssertEqual(try RouteFile.parseGPX(Data(waypointsOnly.utf8)).count, 2)
    }

    func testGPXThatIsEmptyOrBrokenIsRefused() {
        XCTAssertThrowsError(try RouteFile.parseGPX(Data("<gpx></gpx>".utf8)))
        XCTAssertThrowsError(try RouteFile.parseGPX(Data("not xml at all <<<".utf8)))
    }

    // MARK: Status bar

    func testStatusBarArgumentsAreOnlyTheFieldsGiven() throws {
        let override = StatusBarOverride(
            time: "9:41", dataNetwork: "5g", wifiMode: "active", wifiBars: 3, cellularMode: "active", cellularBars: 4,
            operatorName: "DeviceLab", batteryState: .charging, batteryLevel: 87)
        try override.validate()
        XCTAssertEqual(override.arguments, [
            "--time", "9:41", "--dataNetwork", "5g", "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active",
            "--cellularBars", "4", "--operatorName", "DeviceLab", "--batteryState", "charging", "--batteryLevel", "87",
        ])
        XCTAssertEqual(StatusBarOverride(batteryLevel: 5).arguments, ["--batteryLevel", "5"])
        XCTAssertTrue(StatusBarOverride().isEmpty)
    }

    func testStatusBarValuesOutsideSimctlsAreRefused() {
        XCTAssertThrowsError(try StatusBarOverride(wifiBars: 4).validate())
        XCTAssertThrowsError(try StatusBarOverride(cellularBars: 5).validate())
        XCTAssertThrowsError(try StatusBarOverride(batteryLevel: 101).validate())
        XCTAssertThrowsError(try StatusBarOverride(dataNetwork: "6g").validate())
        XCTAssertThrowsError(try StatusBarOverride(time: "").validate())
        XCTAssertThrowsError(try StatusBarOverride(operatorName: String(repeating: "x", count: 65)).validate())
    }

    // MARK: Push, URLs

    func testPushPayloadNeedsApsAndFitsFourKilobytes() throws {
        let ok = try PushPayload.validate(Data(PushPayload.sample.utf8))
        XCTAssertEqual(String(decoding: ok, as: UTF8.self).contains("\n"), false, "written compact")
        XCTAssertThrowsError(try PushPayload.validate(Data("{\"alert\":\"no aps\"}".utf8)))
        XCTAssertThrowsError(try PushPayload.validate(Data("[1]".utf8)))
        XCTAssertThrowsError(try PushPayload.validate(Data("{\"aps\": 1}".utf8)))
        XCTAssertThrowsError(try PushPayload.validate(Data("not json".utf8)))
        let big = "{\"aps\":{\"alert\":\"\(String(repeating: "x", count: 5000))\"}}"
        XCTAssertThrowsError(try PushPayload.validate(Data(big.utf8)))
    }

    func testOpenURLNeedsASchemeAndNoOptionLookalikes() {
        for good in ["https://example.com/a?b=c", "myapp://open/thing", "mailto:a@b.c", "tel:+15551234"] {
            XCTAssertNoThrow(try OpenURL.validate(good), good)
        }
        for bad in ["", "example.com", "-https://x", "--help", "https://a b", "https://x\n", "//x", "1http://x"] {
            XCTAssertThrowsError(try OpenURL.validate(bad), bad)
        }
    }

    // MARK: Biometrics

    func testTheSensorFollowsTheModel() {
        let prefix = ModelProfile.typePrefix
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPhone-16"), .faceID)
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPhone-16-Pro-Max"), .faceID)
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPhone-SE-3rd-generation"), .touchID)
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPad-mini-A17-Pro"), .touchID)
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPad-Air-11-inch-M2"), .touchID)
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPad-Pro-11-inch-M4-8GB"), .faceID)
        XCTAssertEqual(BiometricKind.forModel(prefix + "iPad-Pro-13-inch-M4-8GB"), .faceID)
    }

    func testBiometricNotificationNames() {
        XCTAssertEqual(BiometricNotifications.steps(.faceID, .enroll), [
            ["-s", "com.apple.BiometricKit.enrollmentChanged", "1"], ["-p", "com.apple.BiometricKit.enrollmentChanged"],
        ])
        XCTAssertEqual(BiometricNotifications.steps(.touchID, .unenroll).first, ["-s", "com.apple.BiometricKit.enrollmentChanged", "0"])
        XCTAssertEqual(BiometricNotifications.steps(.faceID, .match), [["-p", "com.apple.BiometricKit_Sim.pearl.match"]])
        XCTAssertEqual(BiometricNotifications.steps(.faceID, .nonmatch), [["-p", "com.apple.BiometricKit_Sim.pearl.nomatch"]])
        XCTAssertEqual(BiometricNotifications.steps(.touchID, .match), [["-p", "com.apple.BiometricKit_Sim.fingerTouch.match"]])
        XCTAssertEqual(BiometricNotifications.steps(.touchID, .nonmatch), [["-p", "com.apple.BiometricKit_Sim.fingerTouch.nomatch"]])
    }

    func testNetworkConditionsAreHonestlyUnsupported() {
        XCTAssertFalse(NetworkConditions.isSupported)
        XCTAssertFalse(EmulatorControlProtocol.capabilities.contains("set_network"))
        XCTAssertTrue(NetworkConditions.reason.contains("simctl"))
        XCTAssertFalse(NetworkConditions.alternatives.isEmpty)
    }
}
