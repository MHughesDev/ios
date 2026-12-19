import EmulatorCore
import XCTest

final class DeviceManagerTests: XCTestCase {
    private func makeManager() throws -> (DeviceManager, StubSimulatorBackend) {
        let backend = StubSimulatorBackend()
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        return (DeviceManager(store: store, backend: backend), backend)
    }

    func testLateContinuationsDoNotTouchRestartedSimulator() async throws {
        let (manager, backend) = try makeManager()
        let phone = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let reset = try await manager.beginReset(phone.id)
        _ = try await manager.continueReset(reset)
        let start = try await manager.beginStart(phone.id)
        _ = try await manager.continueStart(start)
        let stop = try await manager.beginStop(phone.id)
        _ = try await manager.continueStop(stop)
        _ = try await manager.start(phone.id)
        let before = await backend.calls
        _ = try await manager.continueStop(stop)
        _ = try await manager.continueReset(reset)
        _ = try await manager.continueStart(start)
        let after = await backend.calls
        XCTAssertEqual(after, before)
    }

    func testLifecycleThroughTheBackend() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        XCTAssertEqual(created.state, .stopped)
        let udid = try XCTUnwrap(created.simulatorUDID)

        let running = try await manager.start(created.id)
        XCTAssertEqual(running.state, .running)
        let booted = await backend.booted
        XCTAssertEqual(booted, [udid])

        let reset = try await manager.reset(created.id)
        XCTAssertEqual(reset.state, .running)

        let stopped = try await manager.stop(created.id)
        XCTAssertEqual(stopped.state, .stopped)
        let reloaded = try await manager.device(created.id)
        XCTAssertEqual(reloaded.state, .stopped)

        let resetStopped = try await manager.reset(created.id)
        XCTAssertEqual(resetStopped.state, .stopped)

        try await manager.delete(created.id)
        let devices = try await manager.devices()
        XCTAssertEqual(devices, [])
        let calls = await backend.calls
        XCTAssertEqual(calls, [
            .create(udid), .boot(udid), .shutdown(udid), .erase(udid), .boot(udid), .shutdown(udid),
            .erase(udid), .delete(udid),
        ])
    }

    func testBackendFailureLeavesTheDeviceInError() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        await backend.failNext(with: .failed("boot failed"))
        let failed = try await manager.start(created.id)
        XCTAssertEqual(failed.state, .error)
        XCTAssertEqual(failed.lastError, "boot failed")
        // From error the device can be started again, and the error clears.
        let running = try await manager.start(created.id)
        XCTAssertEqual(running.state, .running)
        XCTAssertNil(running.lastError)
    }

    func testRefusedTransitionChangesNothing() async throws {
        let (manager, _) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        do {
            try await manager.stop(created.id)
            XCTFail("stopping a stopped device must be refused")
        } catch let error as DeviceManagerError {
            XCTAssertEqual(error, .transition(TransitionError(state: .stopped, event: .stop)))
        }
        let reloaded = try await manager.device(created.id)
        XCTAssertEqual(reloaded.state, .stopped)
    }

    func testUnknownDeviceAndInvalidSpec() async throws {
        let (manager, _) = try makeManager()
        let id = UUID()
        do {
            try await manager.start(id)
            XCTFail("expected unknownDevice")
        } catch let error as DeviceManagerError {
            XCTAssertEqual(error, .unknownDevice(id))
        }
        var spec = Fixtures.spec
        spec.display.scale = 0
        do {
            try await manager.create(name: "Bad", spec: spec)
            XCTFail("expected an invalid spec")
        } catch is SpecError {}
        let devices = try await manager.devices()
        XCTAssertEqual(devices, [])
    }

    func testCatalogComesFromTheBackend() async throws {
        let (manager, _) = try makeManager()
        let catalog = try await manager.catalog()
        XCTAssertEqual(catalog, StubSimulatorBackend.defaultCatalog)
    }
}
