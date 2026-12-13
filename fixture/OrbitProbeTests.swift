import XCTest

final class OrbitProbeTests: XCTestCase {
    func testSaveAndRestart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textFields["draft"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        let value = app.staticTexts["saved"]
        XCTAssertEqual(value.label, "Empty")
        field.tap()
        field.typeText("orbit")
        app.buttons["Save"].tap()
        XCTAssertEqual(value.label, "orbit")
        app.terminate()
        app.launch()
        XCTAssertTrue(value.waitForExistence(timeout: 30))
        XCTAssertEqual(value.label, "orbit")
    }
}
