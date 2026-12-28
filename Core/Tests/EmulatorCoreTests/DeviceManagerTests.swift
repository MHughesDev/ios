import EmulatorCore
import XCTest

final class DeviceManagerTests: XCTestCase {
    private func makeManager() throws -> (DeviceManager, StubSimulatorBackend) {
        let backend = StubSimulatorBackend()
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        return (DeviceManager(store: store, backend: backend), backend)
    }

    func testClipboardIsIsolatedAndAnEraseClearsOnlyItsTarget() async throws {
        let (manager, _) = try makeManager()
        let a = try await manager.create(name: "A", spec: Fixtures.spec)
        let b = try await manager.create(name: "B", spec: Fixtures.spec)
        _ = try await manager.start(a.id)
        _ = try await manager.start(b.id)
        try await manager.pasteboard(a.id, text: "first")
        let untouched = try await manager.pasteboardText(b.id)
        XCTAssertNil(untouched)
        try await manager.pasteboard(b.id, text: "second")
        _ = try await manager.reset(a.id)
        let erased = try await manager.pasteboardText(a.id)
        let remaining = try await manager.pasteboardText(b.id)
        XCTAssertNil(erased)
        XCTAssertEqual(remaining, "second")
    }

    func testAReadThatCompletesAfterResetOfTheSameSimulatorIsDiscarded() async throws {
        let backend = FakeEmulatorBackend(delayMilliseconds: 0)
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        let manager = DeviceManager(store: store, backend: backend)
        let phone = try await manager.create(name: "A", spec: Fixtures.spec)
        _ = try await manager.start(phone.id)
        try await manager.pasteboard(phone.id, text: "old")
        await backend.duringNextClipboardRead {
            _ = try await manager.reset(phone.id)
        }
        do {
            _ = try await manager.pasteboardText(phone.id)
            XCTFail("A read from before the reset reached the caller")
        } catch let error as BackendError {
            XCTAssertEqual(error, .failed("The simulator changed during the read."))
        }
        let current = try await manager.pasteboardText(phone.id)
        XCTAssertNil(current)
    }

    func testOpenSwitchAndRecoverAfterHostRestart() async throws {
        let (manager, backend) = try makeManager()
        let a = try await manager.create(name: "A", spec: Fixtures.spec)
        let b = try await manager.create(name: "B", spec: Fixtures.spec)
        let udid = try XCTUnwrap(a.simulatorUDID)
        let other = try XCTUnwrap(b.simulatorUDID)
        _ = try await manager.openInWindow(a.id)
        _ = try await manager.openInWindow(b.id)
        _ = try await manager.openInWindow(a.id)
        let before = await backend.calls
        XCTAssertEqual(before, [.create(udid), .create(other), .boot(udid), .boot(other)])
        _ = try await manager.stopInWindow(b.id)
        try await backend.shutdown(udid: udid)  // A still says running on disk.
        let recovered = try await manager.openInWindow(a.id)
        XCTAssertEqual(recovered.state, .running)
        let booted = await backend.booted
        XCTAssertEqual(booted, [udid])
        try await manager.delete(a.id)
        let after = await backend.calls
        XCTAssertEqual(Array(after.suffix(2)), [.shutdown(udid), .delete(udid)])
    }

    func testRetryFailedBootAndKeepDeviceLabDevicesSeparate() async throws {
        let (manager, backend) = try makeManager()
        let phone = try await manager.create(name: "A", spec: Fixtures.spec)
        await backend.failNext(with: .failed("boot error"))
        let failed = try await manager.openInWindow(phone.id)
        XCTAssertEqual(failed.state, .error)
        XCTAssertEqual(DeviceRow(record: failed, runtimeMissing: false).openTitle, "Retry")
        let retried = try await manager.openInWindow(phone.id)
        XCTAssertEqual(retried.state, .running)
        let control = ControlInfo(deviceID: "lab", imageID: "ios", modelID: "phone", cpus: 2, memoryMB: 1024, diskGB: 8)
        let lab = try await manager.create(name: "Lab", spec: Fixtures.spec, control: control)
        XCTAssertNil(DeviceRow(record: lab, runtimeMissing: false).openTitle)
        XCTAssertNil(PhoneFollow.preferred(in: [lab]))
        do {
            _ = try await manager.openInWindow(lab.id)
            XCTFail("Headless devices should be opened in DeviceLab.")
        } catch DeviceManagementError.notAllowed(_) {}
        _ = try await manager.start(lab.id)
        do {
            _ = try await manager.stopInWindow(lab.id)
            XCTFail("The desktop window cannot stop DeviceLab devices.")
        } catch DeviceManagementError.notAllowed(_) {}
        let untouched = try await manager.device(lab.id)
        XCTAssertEqual(untouched.state, .running)
    }

    private func sampleApp(platform: String = "iPhoneSimulator", id: String = "org.example.Test") throws -> URL {
        let app = try Fixtures.temporaryDirectory().appendingPathComponent("Test.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleSupportedPlatforms": [platform],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try data.write(to: app.appendingPathComponent("Info.plist"))
        return app
    }

    func testLocalAppInstallThenLaunchAndFailedInstallDoesNotLaunch() async throws {
        let (manager, backend) = try makeManager()
        let phone = try await manager.create(name: "Phone", spec: Fixtures.spec)
        _ = try await manager.openInWindow(phone.id)
        let app = try sampleApp()
        let id = try await manager.installAndLaunchInWindow(app, on: phone.id)
        XCTAssertEqual(id, "org.example.Test")
        let calls = await backend.calls
        XCTAssertEqual(Array(calls.suffix(2)), [.install("Test.app"), .launch(id)])
        await backend.failNext(with: .failed("install failed"))
        do {
            _ = try await manager.installAndLaunchInWindow(app, on: phone.id)
            XCTFail("Installation failed.")
        } catch let error as BackendError {
            XCTAssertEqual(error, .failed("install failed"))
        }
        let after = await backend.calls
        XCTAssertEqual(after, calls)
    }

    func testWindowInstallRefusesOtherTargetsAndInvalidBuildsBeforeCallingBackend() async throws {
        let (manager, backend) = try makeManager()
        let local = try await manager.create(name: "Local", spec: Fixtures.spec)
        let control = ControlInfo(deviceID: "lab", imageID: "ios", modelID: "phone", cpus: 2, memoryMB: 1024, diskGB: 8)
        let lab = try await manager.create(name: "Lab", spec: Fixtures.spec, control: control)
        _ = try await manager.start(lab.id)
        let valid = try sampleApp()
        for record in [local, lab] {
            do {
                _ = try await manager.installAndLaunchInWindow(valid, on: record.id)
                XCTFail("Only local running simulators are eligible.")
            } catch DeviceManagementError.notAllowed(_) {}
        }
        _ = try await manager.openInWindow(local.id)
        let calls = await backend.calls
        let invalid = try [sampleApp(platform: "iPhoneOS"), sampleApp(platform: "MacOSX"), sampleApp(id: "--bad"),
                           valid.deletingLastPathComponent().appendingPathComponent("Test.ipa")]
        for app in invalid {
            do {
                _ = try await manager.installAndLaunchInWindow(app, on: local.id)
                XCTFail("Expected refusal for \(app.path)")
            } catch is BackendError {}
        }
        let after = await backend.calls
        XCTAssertEqual(after, calls)
        XCTAssertFalse(calls.contains(.install("Test.app")))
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
