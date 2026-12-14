import EmulatorCore
import XCTest

final class DeviceSpecTests: XCTestCase {
    func testPointsAndRotation() {
        let display = Fixtures.spec.display
        XCTAssertEqual(display.widthPoints, 393)
        XCTAssertEqual(display.heightPoints, 852)
        XCTAssertEqual(display.rotated, Display(widthPixels: 2556, heightPixels: 1179, scale: 3))
    }

    func testValidSpecPasses() throws {
        try Fixtures.spec.validate()
        XCTAssertEqual(Fixtures.spec.resourcesNote, DeviceSpec.sharedResourcesNote)
        XCTAssertEqual(Fixtures.spec.runtime.displayName, "iOS 18.4")
    }

    func testInvalidSpecsAreRefused() {
        var spec = Fixtures.spec
        spec.display.scale = 4
        XCTAssertThrowsError(try spec.validate())
        spec = Fixtures.spec
        spec.display.widthPixels = 0
        XCTAssertThrowsError(try spec.validate())
        spec = Fixtures.spec
        spec.model.identifier = ""
        XCTAssertThrowsError(try spec.validate())
        spec = Fixtures.spec
        spec.runtime.identifier = ""
        XCTAssertThrowsError(try spec.validate())
    }

    func testSpecRoundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(Fixtures.spec)
        XCTAssertEqual(try JSONDecoder().decode(DeviceSpec.self, from: data), Fixtures.spec)
    }
}
