import EmulatorCore
import Foundation
import XCTest

final class ExtendedControlSessionTests: XCTestCase {
    private let success = ExtendedControlSession.Report(message: "Read clipboard", isError: false)
    private let failure = ExtendedControlSession.Report(message: "Request failed", isError: true)

    func testSwitchClearsClipboardAndResultAndRejectsOldEditor() throws {
        var session = ExtendedControlSession()
        session.select(UUID())
        let editor = session.editorID
        let request = try XCTUnwrap(session.begin())
        session.finish(request, report: success, clipboard: "first device")
        XCTAssertEqual(session.clipboardText, "first device")
        XCTAssertEqual(session.report, success)

        session.select(UUID())
        XCTAssertNil(session.report)
        XCTAssertEqual(session.clipboardText, "")
        XCTAssertNotEqual(session.editorID, editor)
        session.editClipboard("late edit", from: editor)
        XCTAssertEqual(session.clipboardText, "")
    }

    func testLateReadAndFailureCannotCompleteNewDevicesCommand() throws {
        var session = ExtendedControlSession()
        session.select(UUID())
        let old = try XCTUnwrap(session.begin())
        let next = UUID()
        session.select(next)
        session.editClipboard("draft", from: session.editorID)
        let current = try XCTUnwrap(session.begin())
        XCTAssertEqual(current.deviceID, next)
        session.finish(old, report: success, clipboard: "old text")
        session.finish(old, report: failure)
        XCTAssertNil(session.report)
        XCTAssertEqual(session.pending, current)
        XCTAssertEqual(session.clipboardText, "draft")
        session.finish(current, report: success)
        XCTAssertNil(session.pending)
        XCTAssertEqual(session.report, success)
        XCTAssertEqual(session.clipboardText, "draft")
    }

    func testStopAndReselectSameDeviceRejectsOldRequest() throws {
        var session = ExtendedControlSession()
        let device = UUID()
        session.select(device)
        let old = try XCTUnwrap(session.begin())
        session.select(nil)
        XCTAssertNil(session.begin())
        session.select(device)
        let current = try XCTUnwrap(session.begin())
        XCTAssertNotEqual(old, current)
        session.finish(old, report: success, clipboard: "previous session")
        XCTAssertNil(session.report)
        XCTAssertEqual(session.pending, current)
        XCTAssertEqual(session.clipboardText, "")
        session.finish(current, report: failure)
        XCTAssertEqual(session.report, failure)
    }

    func testRefreshKeepsDraftAndOnlyOneRequestCanRun() throws {
        var session = ExtendedControlSession()
        let device = UUID()
        session.select(device)
        let editor = session.editorID
        session.editClipboard("draft", from: editor)
        let request = try XCTUnwrap(session.begin())
        session.select(device)
        XCTAssertNil(session.begin())
        XCTAssertEqual(session.pending, request)
        XCTAssertEqual(session.editorID, editor)
        XCTAssertEqual(session.clipboardText, "draft")
        session.finish(request, report: success, clipboard: "")
        XCTAssertEqual(session.clipboardText, "")
    }

    func testRepeatedReadRestoresSameTextAfterEditing() throws {
        var session = ExtendedControlSession()
        session.select(UUID())
        for _ in 0..<2 {
            session.editClipboard("typed", from: session.editorID)
            let request = try XCTUnwrap(session.begin())
            session.finish(request, report: success, clipboard: "from device")
            XCTAssertEqual(session.clipboardText, "from device")
        }
    }
}
