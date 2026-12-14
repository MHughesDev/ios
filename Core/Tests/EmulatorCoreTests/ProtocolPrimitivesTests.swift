import XCTest
@testable import EmulatorCore

final class ProtocolPrimitivesTests: XCTestCase {
    func testAcceptKeyMatchesRFC6455Example() {
        XCTAssertEqual(WebSocket.acceptKey(for: "dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }

    func testSHA1OfABC() {
        let hex = SHA1.hash(Array("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "a9993e364706816aba3e25717850c26c9cd0d89d")
    }

    func testKeyMapShiftedAndPlainCharacters() throws {
        let lower = try XCTUnwrap(KeyMap.stroke(for: "a"))
        let upper = try XCTUnwrap(KeyMap.stroke(for: "A"))
        XCTAssertEqual(lower.usage, 0x04)
        XCTAssertEqual(upper.usage, 0x04)
        XCTAssertFalse(lower.shift)
        XCTAssertTrue(upper.shift)
        XCTAssertNil(KeyMap.stroke(for: "世"))
    }
}
