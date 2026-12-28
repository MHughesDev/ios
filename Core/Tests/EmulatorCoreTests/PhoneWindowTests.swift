@testable import EmulatorCore
import XCTest

/// IOS-E4's pure logic: skins, the DL-15 sizes, the layout at each scale and rotation, touch mapping, keys, pacing.
final class PhoneWindowTests: XCTestCase {
    private func model(_ name: String, _ family: DeviceFamily = .phone) -> DeviceModel {
        DeviceModel(identifier: "com.apple.CoreSimulator.SimDeviceType." + name.replacingOccurrences(of: " ", with: "-"), name: name, family: family)
    }

    private func layout(_ name: String, family: DeviceFamily = .phone, _ orientation: PhoneOrientation = .portrait,
                        _ scale: ScaleOption = .percent100, backing: Double = 2) -> PhoneLayout {
        let m = model(name, family)
        return PhoneLayout(skin: SkinCatalog.skin(for: m), display: DisplayCatalog.display(for: m), orientation: orientation, scale: scale, backingScale: backing)
    }

    // MARK: Skins and the DL-15 sizes

    func testSkinStyles() {
        let expected: [(String, DeviceFamily, SkinStyle)] = [
            ("iPhone SE (3rd generation)", .phone, .homeButton),
            ("iPhone 8", .phone, .homeButton),
            ("iPhone 13", .phone, .notch),
            ("iPhone 14", .phone, .notch),
            ("iPhone 14 Pro", .phone, .dynamicIsland),
            ("iPhone 16", .phone, .dynamicIsland),
            ("iPhone 16 Pro Max", .phone, .dynamicIsland),
            ("iPhone 17 Air", .phone, .dynamicIsland),
            ("iPad (9th generation)", .pad, .padHomeButton),
            ("iPad Air 11-inch (M2)", .pad, .padEdgeToEdge),
            ("iPad mini (A17 Pro)", .pad, .padEdgeToEdge),
        ]
        for (name, family, style) in expected {
            XCTAssertEqual(SkinCatalog.style(for: model(name, family)), style, name)
        }
    }

    func testDL15Sizes() {
        func d(_ name: String, _ f: DeviceFamily = .phone) -> [Int] {
            let x = DisplayCatalog.display(for: model(name, f))
            return [x.widthPixels, x.heightPixels, x.scale]
        }
        XCTAssertEqual(d("iPhone SE (3rd generation)"), [750, 1334, 2])
        XCTAssertEqual(d("iPhone 16"), [1179, 2556, 3])
        XCTAssertEqual(d("iPhone 16 Pro Max"), [1320, 2868, 3])
        XCTAssertEqual(d("iPad mini (A17 Pro)", .pad), [1488, 2266, 2])
        XCTAssertEqual(d("iPad Air 11-inch (M2)", .pad), [1640, 2360, 2])
        XCTAssertEqual(d("iPad Pro 11-inch (M4)", .pad), [1668, 2420, 2])
        XCTAssertEqual(d("iPad Pro 13-inch (M4)", .pad), [2064, 2752, 2])
    }

    func testAirProfileNeedsTheInstalledDeviceTypeAndMatchesTheWindow() throws {
        let installed = StubSimulatorBackend.defaultCatalog
        let air = try XCTUnwrap(ProtocolCatalog(installed).model("ipad-air-11-m2"))
        XCTAssertEqual(air.profile.kind, "tablet")
        XCTAssertEqual(air.profile.display, DisplayCatalog.display(for: air.deviceModel))
        XCTAssertEqual(air.profile.display.widthPixels, 1640)
        XCTAssertEqual(air.profile.display.heightPixels, 2360)
        let phones = BackendCatalog(models: installed.models.filter { $0.family == .phone }, runtimes: installed.runtimes)
        XCTAssertNil(ProtocolCatalog(phones).model("ipad-air-11-m2"))
    }

    func testBezelRotatesWithThePhone() {
        let b = PhoneInsets(top: 1, left: 2, bottom: 3, right: 4)
        XCTAssertEqual(b.rotated(quarterTurns: 1), PhoneInsets(top: 2, left: 3, bottom: 4, right: 1))
        XCTAssertEqual(b.rotated(quarterTurns: 2), PhoneInsets(top: 3, left: 4, bottom: 1, right: 2))
        XCTAssertEqual(b.rotated(quarterTurns: 4), b)
        XCTAssertEqual(b.rotated(quarterTurns: -1), b.rotated(quarterTurns: 3))
    }

    func testFullScreenFitsWithoutCroppingAndKeepsTouchCoordinates() {
        let wide = PhoneSize(width: 1920, height: 1080)
        for scale in ScaleOption.allCases {
            let portrait = layout("iPhone 16", .portrait, scale).fullScreenSize(in: wide)
            XCTAssertEqual(portrait.height, 1080, accuracy: 0.001)
            XCTAssertEqual(portrait.width, 1080 * 1179.0 / 2556, accuracy: 0.001)
            let turned = layout("iPhone 16", .landscapeRight, scale).fullScreenSize(in: wide)
            XCTAssertEqual(turned.width, 1920, accuracy: 0.001)
            XCTAssertEqual(turned.height, 1920 * 1179.0 / 2556, accuracy: 0.001)
            let point = TouchMapper.fractions(
                point: PhonePoint(x: turned.width, y: turned.height / 2), drawn: turned, orientation: .landscapeRight)
            XCTAssertEqual(point, PhonePoint(x: 0.5, y: 0))
        }
        let zero = PhoneSize(width: 0, height: 0)
        XCTAssertEqual(layout("iPad mini", family: .pad).fullScreenSize(in: zero), zero)
        XCTAssertEqual(layout("iPhone 16").fullScreenSize(in: PhoneSize(width: .infinity, height: 100)), zero)
    }

    // MARK: Layout snapshots (golden text)

    func testSnapshotIPhone16At100() {
        XCTAssertEqual(layout("iPhone 16").snapshot, """
            skin dynamicIsland portrait 100% zoom 1.0
            screen 393.0x852.0 at 14.0,14.0
            body 421.0x880.0 r69.0 screen-r55.0
            window 515.0x920.0 frame-max-width 786
            """)
    }

    func testSnapshotIPhone16Landscape() {
        XCTAssertEqual(layout("iPhone 16", .landscapeRight).snapshot, """
            skin dynamicIsland rot90 100% zoom 1.0
            screen 852.0x393.0 at 14.0,14.0
            body 880.0x421.0 r69.0 screen-r55.0
            window 974.0x520.0 frame-max-width 786
            """)
    }

    func testSnapshotIPhone16PixelAccurate() {
        XCTAssertEqual(layout("iPhone 16", .portrait, .pixelAccurate).snapshot, """
            skin dynamicIsland portrait Pixel accurate zoom 1.5
            screen 589.5x1278.0 at 21.0,21.0
            body 631.5x1320.0 r103.5 screen-r82.5
            window 725.5x1360.0 frame-max-width 0
            """)
    }

    func testSnapshotSE() {
        XCTAssertEqual(layout("iPhone SE (3rd generation)").snapshot, """
            skin homeButton portrait 100% zoom 1.0
            screen 375.0x667.0 at 20.0,82.0
            body 415.0x841.0 r56.0 screen-r4.0
            window 509.0x881.0 frame-max-width 750
            """)
    }

    func testScaleOptions() {
        XCTAssertEqual(ScaleOption.allCases.map(\.rawValue), ["50%", "75%", "100%", "Pixel accurate"])
        XCTAssertEqual(ScaleOption.percent50.zoom(displayScale: 3, backingScale: 2), 0.5)
        XCTAssertEqual(ScaleOption.percent75.zoom(displayScale: 3, backingScale: 2), 0.75)
        XCTAssertEqual(ScaleOption.pixelAccurate.zoom(displayScale: 3, backingScale: 2), 1.5)
        XCTAssertEqual(ScaleOption.pixelAccurate.zoom(displayScale: 2, backingScale: 2), 1)
        XCTAssertEqual(ScaleOption.pixelAccurate.zoom(displayScale: 3, backingScale: 3), 1)
        let half = layout("iPhone 16", .portrait, .percent50)
        XCTAssertEqual(half.screenSize, PhoneSize(width: 196.5, height: 426))
        // The skin shrinks with the screen: 14 points of bezel are 7.
        XCTAssertEqual(half.bezel.left, 7)
        XCTAssertEqual(half.frameMaxWidth, 393)  // 196.5 points on a 2x display
    }

    func testRotationSwapsSizesAndKeepsTheWindowRoomForTheToolbar() {
        let portrait = layout("iPhone 16")
        let landscape = layout("iPhone 16", .landscapeLeft)
        XCTAssertEqual(portrait.screenSize.width, landscape.screenSize.height)
        XCTAssertEqual(portrait.bodySize.height, landscape.bodySize.width)
        XCTAssertGreaterThanOrEqual(landscape.windowSize().height, 480 + PhoneLayout.shadowMargin * 2)
    }

    func testOrientationMath() {
        XCTAssertEqual(PhoneOrientation.portrait.rotatedClockwise, .landscapeRight)
        XCTAssertEqual(PhoneOrientation.portrait.rotatedCounterClockwise, .landscapeLeft)
        XCTAssertEqual(PhoneOrientation(quarterTurns: -5).quarterTurns, 3)
        XCTAssertEqual(PhoneOrientation.landscapeLeft.shortestTurn(from: .portrait), -90)
        XCTAssertEqual(PhoneOrientation.portrait.shortestTurn(from: .landscapeLeft), 90)
        XCTAssertEqual(PhoneOrientation.upsideDown.shortestTurn(from: .portrait), 180)
        XCTAssertEqual(PhoneOrientation.portrait.shortestTurn(from: .portrait), 0)
    }

    // MARK: Input

    func testTouchFractionsPortrait() {
        let drawn = PhoneSize(width: 200, height: 400)
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 50, y: 100), drawn: drawn, orientation: .portrait), PhonePoint(x: 0.25, y: 0.25))
        // Outside the screen clamps (a drag that leaves the glass).
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: -10, y: 500), drawn: drawn, orientation: .portrait), PhonePoint(x: 0, y: 1))
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 1, y: 1), drawn: PhoneSize(width: 0, height: 0), orientation: .portrait), PhonePoint(x: 0, y: 0))
    }

    func testTouchFractionsRotated() {
        // Drawn landscape, 400 wide and 200 high. The portrait top left corner shows at the top right when the
        // phone is turned clockwise, and at the bottom left when it is turned counter-clockwise.
        let drawn = PhoneSize(width: 400, height: 200)
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 400, y: 0), drawn: drawn, orientation: .landscapeRight), PhonePoint(x: 0, y: 0))
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 0, y: 0), drawn: drawn, orientation: .landscapeRight), PhonePoint(x: 0, y: 1))
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 0, y: 200), drawn: drawn, orientation: .landscapeLeft), PhonePoint(x: 0, y: 0))
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 400, y: 200), drawn: drawn, orientation: .landscapeLeft), PhonePoint(x: 0, y: 1))
        XCTAssertEqual(TouchMapper.fractions(point: PhonePoint(x: 100, y: 50), drawn: PhoneSize(width: 200, height: 400), orientation: .upsideDown), PhonePoint(x: 0.5, y: 0.875))
        // The centre maps to the centre in every orientation.
        for q in 0..<4 {
            let size = q % 2 == 1 ? PhoneSize(width: 400, height: 200) : PhoneSize(width: 200, height: 400)
            let p = TouchMapper.fractions(point: PhonePoint(x: size.width / 2, y: size.height / 2), drawn: size, orientation: PhoneOrientation(quarterTurns: q))
            XCTAssertEqual(p.x, 0.5, accuracy: 1e-9)
            XCTAssertEqual(p.y, 0.5, accuracy: 1e-9)
        }
    }

    func testScrollDrag() {
        var drag = ScrollDragSynthesizer(start: PhonePoint(x: 100, y: 200), bounds: PhoneSize(width: 200, height: 400))
        XCTAssertEqual(drag.scroll(dx: 0, dy: -30), PhonePoint(x: 100, y: 170))
        XCTAssertEqual(drag.scroll(dx: 500, dy: -500), PhonePoint(x: 200, y: 0), "held inside the screen")
        var classic = ScrollDragSynthesizer(start: PhonePoint(x: 10, y: 10), bounds: PhoneSize(width: 200, height: 400), natural: false)
        XCTAssertEqual(classic.scroll(dx: 0, dy: 5), PhonePoint(x: 10, y: 5))
    }

    func testKeyMap() {
        XCTAssertEqual(HIDKeyMap.usage(forMacKeyCode: 0), 0x04)  // a
        XCTAssertEqual(HIDKeyMap.usage(forMacKeyCode: 6), 0x1D)  // z
        XCTAssertEqual(HIDKeyMap.usage(forMacKeyCode: 29), 0x27)  // 0
        XCTAssertEqual(HIDKeyMap.usage(forMacKeyCode: 36), 0x28)  // return
        XCTAssertEqual(HIDKeyMap.usage(forMacKeyCode: 51), 0x2A)  // backspace
        XCTAssertEqual(HIDKeyMap.usage(forMacKeyCode: 126), 0x52)  // up
        XCTAssertNil(HIDKeyMap.usage(forMacKeyCode: 55), "modifiers are flag changes, not key codes")
        // Every usage is distinct and on the keyboard page's letters, digits and keys range.
        let usages = HIDKeyMap.table.values
        XCTAssertEqual(Set(usages).count, usages.count)
        XCTAssertTrue(usages.allSatisfy { (0x04...0x52).contains($0) })
        // Letters a to z are all there.
        XCTAssertEqual(Set(HIDKeyMap.table.values).intersection(0x04...0x1D).count, 26)
    }

    func testControlActions() {
        XCTAssertEqual(ControlAction.action(for: .home), .press(.home))
        XCTAssertEqual(ControlAction.action(for: .lock), .press(.lock))
        XCTAssertEqual(ControlAction.action(for: .volumeUp), .press(.volumeUp))
        XCTAssertEqual(ControlAction.action(for: .volumeDown), .press(.volumeDown))
        XCTAssertEqual(ControlAction.action(for: .rotateLeft), .rotate(clockwise: false))
        XCTAssertEqual(ControlAction.action(for: .rotateRight), .rotate(clockwise: true))
        XCTAssertEqual(ControlAction.action(for: .screenshot), .screenshot)
        XCTAssertEqual(ControlAction.action(for: .shake), .shake)
        for control in DeviceControl.allCases { _ = ControlAction.action(for: control) }
    }

    func testFramePacer() {
        var pacer = FramePacer(targetFPS: 20, maxDelay: 2)
        XCTAssertEqual(pacer.delay(lastDuration: 0.02, succeeded: true), 0.03, accuracy: 1e-9)
        XCTAssertEqual(pacer.delay(lastDuration: 0.5, succeeded: true), 0.005, accuracy: 1e-9, "a slow frame is not delayed further")
        XCTAssertEqual(pacer.delay(lastDuration: 0, succeeded: false), 0.25)
        XCTAssertEqual(pacer.delay(lastDuration: 0, succeeded: false), 0.5)
        for _ in 0..<10 { _ = pacer.delay(lastDuration: 0, succeeded: false) }
        XCTAssertEqual(pacer.delay(lastDuration: 0, succeeded: false), 2)
        _ = pacer.delay(lastDuration: 0, succeeded: true)
        XCTAssertEqual(pacer.failures, 0)
    }
}
