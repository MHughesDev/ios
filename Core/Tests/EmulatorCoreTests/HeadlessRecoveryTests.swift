import Foundation
import XCTest
@testable import EmulatorCore

final class HeadlessRecoveryTests: XCTestCase {
    private func control(_ id: String) -> ControlInfo {
        ControlInfo(deviceID: id, imageID: "ios", modelID: "phone", cpus: 2, memoryMB: 1024, diskGB: 8)
    }

    func testHeadlessDirectoryHasOneOwnerUntilTheDescriptorCloses() throws {
        let root = try Fixtures.temporaryDirectory()
        let other = try Fixtures.temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: other)
        }
        let first = try HeadlessLauncher.claimDirectory(root)
        XCTAssertThrowsError(try HeadlessLauncher.claimDirectory(root)) { error in
            XCTAssertEqual((error as? LaunchFailure)?.status, LaunchStatus.cannotStart)
        }
        try HeadlessLauncher.claimDirectory(other).close()
        try first.close()
        try HeadlessLauncher.claimDirectory(root).close()
    }

    func testNewProcessStopsInterruptedHeadlessWorkAndKeepsStandaloneDeviceRunning() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DeviceStore(directory: directory)
        let backend = StubSimulatorBackend()
        let previous = DeviceManager(store: store, backend: backend)
        let local = try await previous.create(name: "standalone", spec: Fixtures.spec)
        _ = try await previous.start(local.id)
        var stale: [UUID] = []
        for state in DeviceState.allCases where state.isAlive {
            var record = try await previous.create(name: state.rawValue, spec: Fixtures.spec,
                control: control(state.rawValue), guestToken: "stored-token")
            _ = try await previous.start(record.id)
            record.state = state
            try store.save(record)
            stale.append(record.id)
        }

        let restarted = DeviceManager(store: store, backend: backend)
        try await restarted.recoverHeadlessDevices()
        let booted = await backend.booted
        XCTAssertEqual(booted, [try XCTUnwrap(local.simulatorUDID)])
        XCTAssertEqual(try store.load(id: local.id)?.state, .running)
        for id in stale {
            XCTAssertEqual(try store.load(id: id)?.state, .stopped)
            XCTAssertEqual(store.guestToken(id: id), "stored-token")
        }
        let calls = await backend.calls
        try await restarted.recoverHeadlessDevices()
        let repeated = await backend.calls
        XCTAssertEqual(repeated, calls)
    }

    func testInterruptedCreateAndDeleteRemainVisibleWithoutAutomaticErasure() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DeviceStore(directory: directory)
        let backend = StubSimulatorBackend()
        let manager = DeviceManager(store: store, backend: backend)
        let creating = try await manager.beginCreate(name: "one", spec: Fixtures.spec, control: control("one"))
        var deleting = try await manager.create(name: "two", spec: Fixtures.spec, control: control("two"))
        deleting.state = .deleting
        try store.save(deleting)
        let before = await backend.calls
        try await manager.recoverHeadlessDevices()
        let after = await backend.calls
        XCTAssertEqual(after, before)
        XCTAssertEqual(try store.load(id: creating.id)?.state, .error)
        XCTAssertEqual(try store.load(id: deleting.id)?.state, .error)
        try await manager.delete(creating.id)
        try await manager.delete(deleting.id)
        XCTAssertTrue(try store.list().isEmpty)
    }

    func testDamagedRecordsCannotStopOrAdoptAnotherSimulator() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DeviceStore(directory: directory)
        let backend = StubSimulatorBackend()
        let manager = DeviceManager(store: store, backend: backend)
        let local = try await manager.create(name: "standalone", spec: Fixtures.spec)
        _ = try await manager.start(local.id)
        let before = await backend.calls
        for udid in ["booted", try XCTUnwrap(local.simulatorUDID)] {
            try store.save(DeviceRecord(name: udid, spec: Fixtures.spec, state: .running,
                simulatorUDID: udid, control: control(udid)))
        }
        try await manager.recoverHeadlessDevices()
        let records = try await manager.controlDevices()
        XCTAssertEqual(records.count, 2)
        for record in records {
            XCTAssertEqual(record.state, .error)
            do {
                _ = try await manager.device(deviceID: record.name)
                XCTFail("Damaged record accepted for control")
            } catch is BackendError {}
        }
        let after = await backend.calls
        XCTAssertEqual(after, before)
    }

    func testFailedShutdownAndDeleteCanBeRetried() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DeviceStore(directory: directory)
        let backend = StubSimulatorBackend()
        let manager = DeviceManager(store: store, backend: backend)
        let phone = try await manager.create(name: "one", spec: Fixtures.spec, control: control("one"))
        _ = try await manager.start(phone.id)
        await backend.failNext(with: .failed("private backend output"))
        try await manager.recoverHeadlessDevices()
        let failed = try XCTUnwrap(store.load(id: phone.id))
        XCTAssertEqual(failed.state, .error)
        XCTAssertFalse(failed.lastError?.contains("private backend output") ?? true)
        try await manager.recoverHeadlessDevices()
        let booted = await backend.booted
        XCTAssertTrue(booted.isEmpty)
        await backend.failNext(with: .failed("delete unavailable"))
        do {
            try await manager.delete(phone.id)
            XCTFail("Expected failed deletion")
        } catch is BackendError {}
        XCTAssertEqual(try store.load(id: phone.id)?.state, .error)
        try await manager.delete(phone.id)
        XCTAssertNil(try store.load(id: phone.id))
    }
}
