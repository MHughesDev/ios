import EmulatorCore
import XCTest

final class DeviceManagementTests: XCTestCase {
    private func makeManager() throws -> (DeviceManager, StubSimulatorBackend) {
        let backend = StubSimulatorBackend()
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        return (DeviceManager(store: store, backend: backend), backend)
    }

    // MARK: Names

    func testNamesAreTrimmedAndChecked() throws {
        XCTAssertEqual(try DeviceNaming.validate("  Work phone \n"), "Work phone")
        XCTAssertThrowsError(try DeviceNaming.validate("   "))
        XCTAssertThrowsError(try DeviceNaming.validate(String(repeating: "x", count: 65)))
        XCTAssertThrowsError(try DeviceNaming.validate("a\u{0007}b"))
        XCTAssertEqual(try DeviceNaming.validate(String(repeating: "x", count: 64)).count, 64)
    }

    func testCopyAndUniqueNames() {
        XCTAssertEqual(DeviceNaming.unique("iPhone 16", among: []), "iPhone 16")
        XCTAssertEqual(DeviceNaming.unique("iPhone 16", among: ["iphone 16"]), "iPhone 16 2")
        XCTAssertEqual(DeviceNaming.unique("iPhone 16", among: ["iPhone 16", "iPhone 16 2"]), "iPhone 16 3")
        XCTAssertEqual(DeviceNaming.copyName(of: "Phone", existing: ["Phone"]), "Phone copy")
        XCTAssertEqual(DeviceNaming.copyName(of: "Phone", existing: ["Phone", "Phone copy"]), "Phone copy 2")
    }

    // MARK: Actions by state

    func testActionsFollowTheState() {
        XCTAssertEqual(DeviceAction.available(in: .stopped), [.rename, .duplicate, .erase, .delete])
        XCTAssertEqual(DeviceAction.available(in: .running), [.rename, .erase, .delete])
        XCTAssertEqual(DeviceAction.available(in: .quarantined), [.rename, .erase, .delete])
        XCTAssertEqual(DeviceAction.available(in: .error), [.rename, .erase, .delete])
        XCTAssertEqual(DeviceAction.available(in: .starting), [.delete])
        XCTAssertEqual(DeviceAction.available(in: .resetting), [.delete])
        XCTAssertEqual(DeviceAction.available(in: .creating), [.delete])
        XCTAssertEqual(DeviceAction.available(in: .deleting), [])
    }

    // MARK: Create

    func testNewDeviceOptionsAndSpec() async throws {
        let (manager, _) = try makeManager()
        let options = try await manager.newDeviceOptions()
        XCTAssertFalse(options.needsRuntime)
        XCTAssertEqual(options.defaultModel?.name, "iPhone 16")
        XCTAssertEqual(options.defaultRuntime?.version, "18.4")
        XCTAssertEqual(options.models.map(\.family), [.phone, .phone, .pad])  // phones first
        let pad = try XCTUnwrap(options.models.first { $0.family == .pad })
        let spec = try options.spec(model: pad, runtime: try XCTUnwrap(options.defaultRuntime))
        XCTAssertEqual(spec.display, DisplayCatalog.display(for: pad))
        let missing = Runtime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-12-0", version: "12.0")
        XCTAssertThrowsError(try options.spec(model: pad, runtime: missing)) { error in
            XCTAssertTrue("\(error)".contains("not installed"))
        }
    }

    func testNoRuntimeInstalled() async throws {
        let backend = StubSimulatorBackend(catalog: BackendCatalog(models: StubSimulatorBackend.defaultCatalog.models, runtimes: []))
        let manager = DeviceManager(store: DeviceStore(directory: try Fixtures.temporaryDirectory()), backend: backend)
        let options = try await manager.newDeviceOptions()
        XCTAssertTrue(options.needsRuntime)
        XCTAssertNil(options.defaultRuntime)
        XCTAssertTrue(RuntimeHelp.explanation.contains("Settings"))
        XCTAssertTrue(RuntimeHelp.explanation.contains("Components"))
        XCTAssertEqual(RuntimeHelp.steps.count, 4)
    }

    func testDesktopCreateFailureAllowsRetryInThePrivateSet() async throws {
        let fake = try FakeXcrun()
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let manager = DeviceManager(
            store: DeviceStore(directory: paths.devices),
            backend: RealSimulatorBackend(paths: paths, xcrun: fake.executable))
        let options = try await manager.newDeviceOptions()
        let model = try XCTUnwrap(options.defaultModel)
        let runtime = try XCTUnwrap(options.defaultRuntime)
        try fake.set("fail_create", "Invalid runtime: unavailable")
        do {
            _ = try await manager.create(model: model, runtime: runtime, name: nil)
            XCTFail("The sheet must stay open when simctl create fails.")
        } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("Invalid runtime"))
        }
        let remaining = try await manager.devices()
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertFalse(fake.simctlCommands.contains("delete"))
        try fake.set("fail_create", "")
        let created = try await manager.create(model: model, runtime: runtime, name: nil)
        XCTAssertEqual(created.name, model.name)
        XCTAssertNotNil(created.simulatorUDID)
        XCTAssertEqual(fake.setPathsSeen, [paths.deviceSet.path])
    }

    func testResumeSkipsFailedCreationButAllowsFailedBoot() {
        var failed = DeviceRecord(name: "Failed", spec: Fixtures.spec, state: .error)
        let other = DeviceRecord(name: "Other", spec: Fixtures.spec, state: .stopped, simulatorUDID: "B")
        XCTAssertNil(PhoneFollow.preferred(in: [failed]))
        XCTAssertEqual(PhoneFollow.preferred(in: [failed, other], lastID: failed.id), other)
        failed.simulatorUDID = "A"
        XCTAssertEqual(PhoneFollow.preferred(in: [failed, other], lastID: failed.id), failed)
    }

    func testCreateFromTheSheetNamesAndRefusesWhatIsNotInstalled() async throws {
        let (manager, _) = try makeManager()
        let options = try await manager.newDeviceOptions()
        let model = try XCTUnwrap(options.defaultModel)
        let runtime = try XCTUnwrap(options.defaultRuntime)
        let first = try await manager.create(model: model, runtime: runtime, name: nil)
        XCTAssertEqual(first.name, "iPhone 16")
        XCTAssertEqual(first.state, .stopped)
        XCTAssertNil(first.control)
        let second = try await manager.create(model: model, runtime: runtime, name: "  ")
        XCTAssertEqual(second.name, "iPhone 16 2")
        let named = try await manager.create(model: model, runtime: runtime, name: " QA ")
        XCTAssertEqual(named.name, "QA")
        let gone = Runtime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-12-0", version: "12.0")
        do {
            _ = try await manager.create(model: model, runtime: gone, name: nil)
            XCTFail("expected a refusal")
        } catch let error as DeviceManagementError {
            guard case .noRuntime = error else { return XCTFail("\(error)") }
        }
        let count = try await manager.devices().count
        XCTAssertEqual(count, 3)
    }

    // MARK: Rename

    func testRenameChangesTheRecordAndTheSimulator() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let udid = try XCTUnwrap(created.simulatorUDID)
        let renamed = try await manager.rename(created.id, to: " Work phone ")
        XCTAssertEqual(renamed.name, "Work phone")
        let reloaded = try await manager.device(created.id)
        XCTAssertEqual(reloaded.name, "Work phone")
        let calls = await backend.calls
        XCTAssertEqual(calls.last, .rename(udid, "Work phone"))
        // A running device can be renamed too.
        _ = try await manager.start(created.id)
        let again = try await manager.rename(created.id, to: "Running phone")
        XCTAssertEqual(again.state, .running)
    }

    func testRenameRefusesABadNameAndABusyDevice() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        do {
            _ = try await manager.rename(created.id, to: "   ")
            XCTFail("expected a refusal")
        } catch let error as DeviceManagementError {
            guard case .invalidName = error else { return XCTFail("\(error)") }
        }
        let unchanged = try await manager.device(created.id)
        XCTAssertEqual(unchanged.name, "Phone")
        let calls = await backend.calls
        XCTAssertEqual(calls, [.create(try XCTUnwrap(created.simulatorUDID))])

        _ = try await manager.beginStart(created.id)  // now `starting`
        do {
            _ = try await manager.rename(created.id, to: "New")
            XCTFail("expected a refusal")
        } catch let error as DeviceManagementError {
            guard case .notAllowed = error else { return XCTFail("\(error)") }
        }
        do {
            _ = try await manager.rename(UUID(), to: "New")
            XCTFail("expected unknown device")
        } catch let error as DeviceManagerError {
            guard case .unknownDevice = error else { return XCTFail("\(error)") }
        }
    }

    func testBackendFailureOnRenameKeepsTheOldName() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        await backend.failNext(with: .failed("rename failed"))
        do {
            _ = try await manager.rename(created.id, to: "New")
            XCTFail("expected a failure")
        } catch let error as BackendError {
            XCTAssertEqual(error, .failed("rename failed"))
        }
        let kept = try await manager.device(created.id)
        XCTAssertEqual(kept.name, "Phone")
    }

    // MARK: Duplicate

    func testDuplicateClonesAStoppedDevice() async throws {
        let (manager, backend) = try makeManager()
        let control = ControlInfo(deviceID: "dl-1", imageID: "img", modelID: "m", cpus: 2, memoryMB: 4096, diskGB: 20)
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec, control: control, guestToken: "secret")
        let copy = try await manager.duplicate(created.id)
        XCTAssertEqual(copy.name, "Phone copy")
        XCTAssertEqual(copy.state, .stopped)
        XCTAssertEqual(copy.spec, created.spec)
        XCTAssertNil(copy.control)  // the copy is the person's own, not DeviceLab's
        XCTAssertNotEqual(copy.id, created.id)
        XCTAssertNotEqual(copy.simulatorUDID, created.simulatorUDID)
        let copyToken = await manager.store.guestToken(id: copy.id)
        XCTAssertNil(copyToken)
        let calls = await backend.calls
        XCTAssertEqual(calls.last, .clone(try XCTUnwrap(created.simulatorUDID), try XCTUnwrap(copy.simulatorUDID)))
        let second = try await manager.duplicate(created.id)
        XCTAssertEqual(second.name, "Phone copy 2")
        let named = try await manager.duplicate(created.id, name: "Fresh")
        XCTAssertEqual(named.name, "Fresh")
        let controlled = try await manager.controlDevices().count
        XCTAssertEqual(controlled, 1)
        // The copy boots on its own.
        let running = try await manager.start(copy.id)
        XCTAssertEqual(running.state, .running)
    }

    func testDuplicateNeedsAStoppedDevice() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        _ = try await manager.start(created.id)
        do {
            _ = try await manager.duplicate(created.id)
            XCTFail("expected a refusal")
        } catch let error as DeviceManagementError {
            guard case .notAllowed = error else { return XCTFail("\(error)") }
        }
        let devices = try await manager.devices().count
        XCTAssertEqual(devices, 1)
        let calls = await backend.calls
        XCTAssertFalse(calls.contains { if case .clone = $0 { return true } else { return false } })
    }

    func testFailedCloneLeavesNoRecord() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        await backend.failNext(with: .failed("clone failed"))
        do {
            _ = try await manager.duplicate(created.id)
            XCTFail("expected a failure")
        } catch let error as BackendError {
            XCTAssertEqual(error, .failed("clone failed"))
        }
        let devices = try await manager.devices().count
        XCTAssertEqual(devices, 1)
    }

    // MARK: Erase and delete, and the list

    func testEraseAndDeleteAreTheLifecycle() async throws {
        let (manager, backend) = try makeManager()
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let udid = try XCTUnwrap(created.simulatorUDID)
        let erased = try await manager.reset(created.id)
        XCTAssertEqual(erased.state, .stopped)
        try await manager.delete(created.id)
        let devices = try await manager.devices()
        XCTAssertEqual(devices, [])
        let calls = await backend.calls
        XCTAssertEqual(calls, [.create(udid), .erase(udid), .delete(udid)])
    }

    func testRowsFlagARemovedRuntime() async throws {
        let backend = StubSimulatorBackend()
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        let manager = DeviceManager(store: store, backend: backend)
        let kept = try await manager.create(name: "Kept", spec: Fixtures.spec)
        var oldSpec = Fixtures.spec
        oldSpec.runtime = Runtime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-12-0", version: "12.0")
        let old = try await manager.create(name: "Old", spec: oldSpec)
        let rows = try await manager.rows()
        // Records are stored with second precision, so two made in the same second have no fixed order: look rows up by id.
        XCTAssertEqual(Set(rows.map(\.id)), [kept.id, old.id])
        let keptRow = try XCTUnwrap(rows.first { $0.id == kept.id }), oldRow = try XCTUnwrap(rows.first { $0.id == old.id })
        XCTAssertFalse(keptRow.runtimeMissing)
        XCTAssertTrue(oldRow.runtimeMissing)
        XCTAssertEqual(keptRow.subtitle, "iPhone 16 · iOS 18.4")
        XCTAssertEqual(keptRow.statusText, "Stopped")
        XCTAssertEqual(oldRow.statusText, "Stopped (runtime not installed)")
        XCTAssertEqual(keptRow.actions, [.rename, .duplicate, .erase, .delete])
    }
}
