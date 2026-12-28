import EmulatorCore
import Foundation
import XCTest

final class PhoneScreenshotTargetTests: XCTestCase {
    @MainActor
    func testSelectionChangedBeforeTaskStarts() async throws {
        let screen = UUID()
        let original = PhoneScreenshotTarget(deviceID: UUID(), screenID: screen)
        let replacement = PhoneScreenshotTarget(deviceID: UUID(), screenID: screen)
        let result = try await original.save(
            current: { replacement },
            capture: { _ in XCTFail("Captured the wrong simulator"); return Data() },
            destination: { XCTFail("Offered a stale screenshot"); return nil })
        XCTAssertNil(result)
    }

    @MainActor
    func testSwitchOrStopDuringCaptureDoesNotOpenPanel() async throws {
        let device = UUID()
        let original = PhoneScreenshotTarget(deviceID: device, screenID: UUID())
        // The last case covers switching away and back or restarting the same device.
        let changes: [PhoneScreenshotTarget?] = [
            PhoneScreenshotTarget(deviceID: UUID(), screenID: UUID()), nil,
            PhoneScreenshotTarget(deviceID: device, screenID: UUID()),
        ]
        for change in changes {
            var selected: PhoneScreenshotTarget? = original
            let result = try await original.save(
                current: { selected },
                capture: { id in
                    XCTAssertEqual(id, device)
                    selected = change
                    return Data([1])
                },
                destination: { XCTFail("Offered a screenshot from an old screen"); return nil })
            XCTAssertNil(result)
            XCTAssertFalse(original.isCurrent(selected))
        }
    }

    @MainActor
    func testReopenDuringSavePanelPreservesExistingFile() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("existing.png")
        try Data([9]).write(to: url)
        let device = UUID()
        let original = PhoneScreenshotTarget(deviceID: device, screenID: UUID())
        var selected = original
        let result = try await original.save(
            current: { selected },
            capture: { _ in Data([1]) },
            destination: {
                selected = PhoneScreenshotTarget(deviceID: device, screenID: UUID())
                return url
            })
        XCTAssertNotEqual(selected, original)
        XCTAssertNil(result)
        XCTAssertEqual(try Data(contentsOf: url), Data([9]))
    }

    @MainActor
    func testCurrentScreenSavesRequestedFrame() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("frame.png")
        let device = UUID()
        let target = PhoneScreenshotTarget(deviceID: device, screenID: UUID())
        let result = try await target.save(
            current: { target },
            capture: { id in
                XCTAssertEqual(id, device)
                return Data([1, 2, 3])
            },
            destination: { url })
        XCTAssertEqual(result, url)
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }
}
