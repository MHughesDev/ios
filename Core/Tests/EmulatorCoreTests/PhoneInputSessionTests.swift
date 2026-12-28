import EmulatorCore
import Foundation
import XCTest

final class PhoneInputSessionTests: XCTestCase {
    private let phone = UUID()
    private let tablet = UUID()
    private let start = PhonePoint(x: 0.25, y: 0.25)
    private let last = PhonePoint(x: 0.35, y: 0.7)

    func testSwitchReleasesHeldInputsOnOriginalDevice() throws {
        var session = PhoneInputSession()
        XCTAssertTrue(session.accept(.key(0xE1, true), on: phone))
        XCTAssertTrue(session.accept(.key(4, true), on: phone))
        XCTAssertTrue(session.accept(.touch(.down, start), on: phone))
        XCTAssertTrue(session.accept(.touch(.move, last), on: phone))
        XCTAssertFalse(session.accept(.touch(.up, last), on: tablet))
        XCTAssertFalse(session.accept(.key(4, false), on: tablet))
        let held = try XCTUnwrap(session.release())
        XCTAssertEqual(held.deviceID, phone)
        XCTAssertEqual(held.events, [.touch(.up, last), .key(4, false), .key(0xE1, false)])
        XCTAssertNil(session.release())
        XCTAssertNil(session.deviceID)
        XCTAssertFalse(session.accept(.touch(.up, last), on: tablet))
        XCTAssertFalse(session.accept(.key(4, false), on: tablet))
        XCTAssertTrue(session.accept(.key(4, true), on: tablet))
        XCTAssertTrue(session.accept(.key(4, false), on: tablet))
        XCTAssertNil(session.release())
    }

    func testUnpairedOrRepeatedEventsAreIgnored() {
        var session = PhoneInputSession()
        XCTAssertFalse(session.accept(.touch(.move, last), on: phone))
        XCTAssertFalse(session.accept(.key(0x29, false), on: phone))
        XCTAssertTrue(session.accept(.touch(.down, start), on: phone))
        XCTAssertFalse(session.accept(.touch(.down, last), on: phone))
        XCTAssertTrue(session.isTouching)
        XCTAssertTrue(session.accept(.key(6, true), on: phone))
        XCTAssertFalse(session.accept(.key(6, true), on: phone))
        XCTAssertTrue(session.accept(.touch(.up, last), on: phone))
        XCTAssertFalse(session.isTouching)
        XCTAssertEqual(session.release()?.events, [.key(6, false)])
        XCTAssertFalse(session.accept(.key(6, false), on: phone))
    }
}
