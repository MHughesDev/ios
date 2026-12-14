import EmulatorCore
import XCTest

final class DeviceLifecycleTests: XCTestCase {
    /// The words are DeviceLab's (apps/api/app/lab/fsm.py STATES), so they must not drift.
    func testStatesUseDeviceLabWords() {
        XCTAssertEqual(
            DeviceState.allCases.map(\.rawValue),
            ["creating", "stopped", "starting", "running", "stopping", "resetting", "quarantined", "error", "deleting"])
        XCTAssertEqual(
            DeviceState.allCases.filter(\.isAlive), [.starting, .running, .stopping, .resetting, .quarantined])
    }

    func testEveryEventHasARule() {
        for event in DeviceEvent.allCases {
            XCTAssertNotNil(DeviceLifecycle.table[event], "\(event)")
        }
    }

    func testHappyPath() throws {
        var state = DeviceState.creating
        for (event, expected) in [
            (DeviceEvent.created, DeviceState.stopped), (.start, .starting), (.started, .running),
            (.reset, .resetting), (.resetRunning, .running), (.stop, .stopping), (.stopped, .stopped),
            (.delete, .deleting),
        ] {
            state = try DeviceLifecycle.next(from: state, on: event)
            XCTAssertEqual(state, expected, "\(event)")
        }
    }

    func testQuarantine() throws {
        XCTAssertEqual(try DeviceLifecycle.next(from: .running, on: .quarantine), .quarantined)
        XCTAssertEqual(try DeviceLifecycle.next(from: .resetting, on: .resetFailed), .quarantined)
        XCTAssertEqual(try DeviceLifecycle.next(from: .quarantined, on: .start), .starting)
        XCTAssertEqual(try DeviceLifecycle.next(from: .quarantined, on: .reset), .resetting)
        XCTAssertThrowsError(try DeviceLifecycle.next(from: .stopped, on: .quarantine))
    }

    func testRefusedTransitions() {
        XCTAssertThrowsError(try DeviceLifecycle.next(from: .creating, on: .start)) { error in
            XCTAssertEqual(error as? TransitionError, TransitionError(state: .creating, event: .start))
            XCTAssertEqual("\(error)", "cannot start a device that is creating")
        }
        XCTAssertFalse(DeviceLifecycle.canApply(.started, to: .stopped))
        // Nothing leaves deleting.
        for event in DeviceEvent.allCases {
            XCTAssertFalse(DeviceLifecycle.canApply(event, to: .deleting), "\(event)")
        }
    }

    func testAnyStateButDeletingCanFail() throws {
        for state in DeviceState.allCases where state != .deleting {
            XCTAssertEqual(try DeviceLifecycle.next(from: state, on: .fail), .error)
        }
    }
}
