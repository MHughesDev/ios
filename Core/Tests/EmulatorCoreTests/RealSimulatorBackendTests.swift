@testable import EmulatorCore
import XCTest

final class RealSimulatorBackendTests: XCTestCase {
    private func make(
        runner: RealSimulatorBackend.RunnerSetup? = nil, io: (any SimulatorIOProvider)? = nil
    ) throws -> (FakeXcrun, EmulatorPaths, RealSimulatorBackend) {
        let fake = try FakeXcrun()
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let backend = RealSimulatorBackend(
            paths: paths, xcrun: fake.executable, io: io, runner: runner, bootTimeout: 20)
        return (fake, paths, backend)
    }

    private func manager(
        _ backend: RealSimulatorBackend, paths: EmulatorPaths,
        policy: ReadinessPolicy = ReadinessPolicy(timeout: 3, pollInterval: 0.02)
    ) -> DeviceManager {
        DeviceManager(store: DeviceStore(directory: paths.devices), backend: backend, readiness: policy)
    }

    private func runnerSetup(_ paths: EmulatorPaths, probe: FakeProbe) throws -> RealSimulatorBackend.RunnerSetup {
        let artifact = try RunnerArtifact.load(directory: try RunnerFixture.make())
        return .init(launcher: RunnerLauncher(artifact: artifact, runDirectory: paths.runDirectory), probe: probe)
    }

    // MARK: Catalog

    func testCatalogListsIOSRuntimesAndPhonesAndPadsOnly() async throws {
        let (_, _, backend) = try make()
        let catalog = try await backend.catalog()
        XCTAssertEqual(catalog.runtimes.map(\.version), ["18.4", "17.5"])  // newest first; unavailable and watchOS dropped
        XCTAssertEqual(catalog.runtimes.first?.displayName, "iOS 18.4")
        XCTAssertEqual(catalog.models.map(\.name), ["iPhone 16", "iPad Air 11-inch (M2)"])
        XCTAssertEqual(catalog.models.map(\.family), [.phone, .pad])
    }

    // MARK: Device control in the private set

    func testLifecycleRunsInThePrivateSetAndNeverOpensSimulator() async throws {
        let (fake, paths, backend) = try make()
        let manager = manager(backend, paths: paths)
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        XCTAssertEqual(created.state, .stopped)
        let udid = try XCTUnwrap(created.simulatorUDID)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fake.directory.appendingPathComponent("set-state").path), [udid])

        let running = try await manager.start(created.id)
        XCTAssertEqual(running.state, .running)
        let reset = try await manager.reset(created.id)
        XCTAssertEqual(reset.state, .running)
        let stopped = try await manager.stop(created.id)
        XCTAssertEqual(stopped.state, .stopped)
        let erasedWhileStopped = try await manager.reset(created.id)
        XCTAssertEqual(erasedWhileStopped.state, .stopped)
        try await manager.delete(created.id)
        let remaining = try await manager.devices()
        XCTAssertEqual(remaining, [])

        // Every simctl call used the one private device set under the emulator's data dir.
        XCTAssertEqual(fake.setPathsSeen, [paths.deviceSet.path])
        XCTAssertTrue(paths.deviceSet.path.hasPrefix(paths.dataDirectory.path))
        // Only xcrun simctl and xcodebuild ran: nothing opened Simulator.app.
        let tools = Set(fake.calls.compactMap(\.first))
        XCTAssertTrue(tools.isSubset(of: ["simctl", "xcodebuild"]), "\(tools)")
        XCTAssertFalse(fake.calls.joined().contains { $0.localizedCaseInsensitiveContains("Simulator.app") || $0 == "open" })
        XCTAssertEqual(
            fake.simctlCommands.filter { ["create", "boot", "shutdown", "erase", "delete"].contains($0) },
            ["create", "boot", "shutdown", "erase", "boot", "shutdown", "erase", "delete"])
    }

    func testCreateUsesTheModelAndRuntimeIdentifiers() async throws {
        let (fake, _, backend) = try make()
        _ = try await backend.create(name: "Phone", spec: Fixtures.spec)
        let create = try XCTUnwrap(fake.calls.first { $0.count > 3 && $0[3] == "create" })
        XCTAssertEqual(Array(create.suffix(3)), [
            "Phone", "com.apple.CoreSimulator.SimDeviceType.iPhone-16", "com.apple.CoreSimulator.SimRuntime.iOS-18-4",
        ])
    }

    func testRenameAndCloneRunInThePrivateSet() async throws {
        let (fake, paths, backend) = try make()
        let manager = manager(backend, paths: paths)
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let udid = try XCTUnwrap(created.simulatorUDID)

        let renamed = try await manager.rename(created.id, to: "Work phone")
        XCTAssertEqual(renamed.name, "Work phone")
        let copy = try await manager.duplicate(created.id)
        XCTAssertEqual(copy.name, "Work phone copy")
        let copyUDID = try XCTUnwrap(copy.simulatorUDID)
        XCTAssertNotEqual(copyUDID, udid)
        XCTAssertEqual(Array(fake.simctlCommands.suffix(2)), ["rename", "clone"])
        XCTAssertEqual(fake.setPathsSeen, [paths.deviceSet.path])

        let devices = try await Simctl(runner: SystemCommandRunner(), xcrun: fake.executable, deviceSet: paths.deviceSet).devices()
        XCTAssertEqual(Set(devices.map(\.name)), ["Work phone", "Work phone copy"])

        // simctl cannot clone a booted simulator; the manager refuses first.
        _ = try await manager.start(created.id)
        do {
            _ = try await manager.duplicate(created.id)
            XCTFail("expected a refusal")
        } catch is DeviceManagementError {}
        do {
            _ = try await backend.clone(udid: udid, name: "x")
            XCTFail("expected simctl to refuse")
        } catch let error as BackendError {
            XCTAssertTrue(error.description.contains("clone"), error.description)
        }
        let rows = try await manager.rows()
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { !$0.runtimeMissing })
    }

    func testBootAndShutdownAreIdempotent() async throws {
        let (_, _, backend) = try make()
        let udid = try await backend.create(name: "Phone", spec: Fixtures.spec)
        try await backend.boot(udid: udid)
        try await backend.boot(udid: udid)
        try await backend.shutdown(udid: udid)
        try await backend.shutdown(udid: udid)
    }

    func testUnknownSimulatorAndFailures() async throws {
        let (fake, _, backend) = try make()
        let missing = "00000000-0000-0000-0000-00000000dead"
        do {
            try await backend.boot(udid: missing)
            XCTFail("expected an error")
        } catch let error as BackendError {
            XCTAssertEqual(error, .unknownSimulator(missing))
        }
        try fake.set("fail_create", "Invalid runtime: unavailable")
        do {
            _ = try await backend.create(name: "x", spec: Fixtures.spec)
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .failed(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.contains("simctl create failed: Invalid runtime"), message)
            XCTAssertTrue(message.contains("downloadPlatform"), "the runtime hint is missing: \(message)")
        }
    }

    func testMissingXcrunIsUnavailable() async throws {
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let backend = RealSimulatorBackend(paths: paths, xcrun: "/nonexistent/xcrun")
        do {
            _ = try await backend.catalog()
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .unavailable(let why) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(why.contains("/nonexistent/xcrun"), why)
        }
    }

    // MARK: Apps

    func testInstallLaunchTerminate() async throws {
        let (fake, _, backend) = try make()
        let udid = try await backend.create(name: "Phone", spec: Fixtures.spec)
        try await backend.boot(udid: udid)
        let app = try Fixtures.temporaryDirectory().appendingPathComponent("Probe.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try await backend.install(app: app, udid: udid)
        try await backend.launch(bundleID: "com.example.Probe", udid: udid)
        try await backend.terminate(bundleID: "com.example.Probe", udid: udid)
        XCTAssertEqual(
            fake.simctlCommands.filter { ["install", "launch", "terminate"].contains($0) }, ["install", "launch", "terminate"])

        // Things that are not an .app bundle or a bundle identifier never reach simctl.
        do {
            try await backend.install(app: app.deletingLastPathComponent(), udid: udid)
            XCTFail("expected an error")
        } catch {}
        for bad in ["", "--help", "com example", "a;b"] {
            do {
                try await backend.launch(bundleID: bad, udid: udid)
                XCTFail("expected an error for \(bad)")
            } catch {}
        }
        XCTAssertEqual(fake.simctlCommands.filter { $0 == "launch" }.count, 1)
    }

    // MARK: Readiness

    func testReadinessStagesWithoutARunner() async throws {
        let (fake, _, backend) = try make()
        let udid = try await backend.create(name: "Phone", spec: Fixtures.spec)
        var readiness = try await backend.readiness(udid: udid)
        XCTAssertEqual(readiness.stage, .notBooted)
        XCTAssertFalse(readiness.isReady)

        try await backend.boot(udid: udid)
        readiness = try await backend.readiness(udid: udid)
        XCTAssertEqual(readiness.stage, .springBoard)
        XCTAssertTrue(readiness.isReady, "without a runner SpringBoard is the last stage")

        try fake.set("springboard", "never")
        readiness = try await backend.readiness(udid: udid)
        XCTAssertEqual(readiness.stage, .booted)
        XCTAssertFalse(readiness.isUsable)
    }

    func testSpringBoardNeverComingUpLeavesTheDeviceInError() async throws {
        let (fake, paths, backend) = try make()
        try fake.set("springboard", "never")
        let manager = manager(backend, paths: paths, policy: ReadinessPolicy(timeout: 0.2, pollInterval: 0.02))
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let failed = try await manager.start(created.id)
        XCTAssertEqual(failed.state, .error)
        XCTAssertTrue(try XCTUnwrap(failed.lastError).contains("SpringBoard"), "\(String(describing: failed.lastError))")
    }

    // MARK: The UI runner

    func testRunnerHelloRequiresAnIOSGuestAndTheExpectedProtocol() {
        func hello(
            id: JSONValue = 1, version: String = RunnerArtifact.protocolName,
            guest: JSONValue = ["name": "devicelab-ios-runner", "version": "0.1.0"],
            os: JSONValue = ["family": "ios", "version": "18.2"],
            methods: JSONValue = ["health", "hello", "tap"]
        ) -> Data {
            let reply: JSONValue = [
                "id": id,
                "result": [
                    "protocol": .string(version), "guest": guest, "os": os, "capabilities": methods,
                ],
            ]
            return reply.encoded()
        }
        XCTAssertTrue(HTTPRunnerProbe.isRunnerHello(hello()))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(id: true)))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(id: 2)))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(version: "devicelab-guest/2")))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(guest: ["version": "0.1.0"])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(guest: ["name": "runner"])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(guest: ["name": 123, "version": "0.1.0"])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(guest: ["name": "runner", "version": false])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(os: ["family": "macos", "version": "15"])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(os: ["family": "ios"])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(os: ["family": "ios", "version": 18])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(methods: ["hello", "health", 42])))
        XCTAssertTrue(HTTPRunnerProbe.isRunnerHello(hello(methods: ["tap"])))
        XCTAssertTrue(HTTPRunnerProbe.isRunnerHello(hello(methods: [])))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(hello(methods: "health")))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(Data(#"{"id":1,"result":null}"#.utf8)))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(Data(#"{"id":1,"error":{}}"#.utf8)))
        XCTAssertFalse(HTTPRunnerProbe.isRunnerHello(Data()))
    }

    func testPrivateRunnerKeepsPathsWithSpacesInSingleArguments() throws {
        let root = try Fixtures.temporaryDirectory().appendingPathComponent("iOS Emulator")
        let paths = EmulatorPaths(dataDirectory: root)
        let launcher = try runnerSetup(paths, probe: FakeProbe()).launcher
        let file = paths.runDirectory.appendingPathComponent("device.xctestrun")
        let args = launcher.xcodebuildArguments(xctestrun: file, udid: "device", deviceSet: paths.deviceSet)
        XCTAssertTrue(args.contains(file.path))
        XCTAssertTrue(args.contains("-DVTSimulatorSetLocation=\(paths.deviceSet.path)"))
        XCTAssertEqual(args.filter { $0.hasPrefix("-DVTSimulatorSetLocation") }.count, 1)
        XCTAssertEqual(args.filter { $0.hasPrefix("id=") }, ["id=device"])
    }

    func testRunnerIsInstalledStartedAndAnswering() async throws {
        let probe = FakeProbe()
        probe.setAnswering(true)
        let fakeAndPaths = try make()
        let (fake, paths, _) = fakeAndPaths
        let setup = try runnerSetup(paths, probe: probe)
        let backend = RealSimulatorBackend(paths: paths, xcrun: fake.executable, runner: setup, bootTimeout: 20)
        let manager = manager(backend, paths: paths)
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let running = try await manager.start(created.id)
        XCTAssertEqual(running.state, .running)
        XCTAssertNil(running.lastError)

        // Both runner apps were installed into the device, then xcodebuild started the test session.
        XCTAssertEqual(fake.simctlCommands.filter { $0 == "install" }.count, 2)
        let xcodebuild = try XCTUnwrap(fake.calls.first { $0.first == "xcodebuild" && $0.dropFirst().first == "test-without-building" })
        XCTAssertTrue(xcodebuild.contains("-only-testing:RunnerUITests/DeviceLabRunnerTests/testServe"))
        XCTAssertTrue(xcodebuild.contains("id=\(try XCTUnwrap(created.simulatorUDID))"))
        XCTAssertEqual(fake.setPathsSeen, [paths.deviceSet.path])
        XCTAssertTrue(xcodebuild.contains("-DVTSimulatorSetLocation=\(paths.deviceSet.path)"))
        let parallel = try XCTUnwrap(xcodebuild.firstIndex(of: "-parallel-testing-enabled"))
        XCTAssertEqual(xcodebuild[parallel + 1], "NO")

        // The endpoint is loopback-only with a per-device token that is not on the command line.
        let endpoint = try await manager.runnerEndpoint(created.id)
        let known = try XCTUnwrap(endpoint)
        XCTAssertGreaterThanOrEqual(known.port, 1024)
        XCTAssertGreaterThanOrEqual(known.token.count, 22)
        XCTAssertFalse(xcodebuild.joined().contains(known.token))
        XCTAssertEqual(probe.endpoints.last, known)

        // The private .xctestrun holds the token and port, is mode 0600, and has __TESTROOT__ resolved.
        let file = try XCTUnwrap(xcodebuild.firstIndex(of: "-xctestrun").map { xcodebuild[$0 + 1] })
        XCTAssertTrue(file.hasPrefix(paths.runDirectory.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: file)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let text = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertTrue(text.contains(known.token))
        XCTAssertTrue(text.contains(String(known.port)))
        XCTAssertFalse(text.contains("__TESTROOT__"))
        XCTAssertTrue(text.contains("<key>KEEP</key>"), "the target's own environment is kept")

        // Stopping ends the session.
        let stopped = try await manager.stop(created.id)
        XCTAssertEqual(stopped.state, .stopped)
        let afterStop = await backend.runnerEndpoint(udid: try XCTUnwrap(created.simulatorUDID))
        XCTAssertNil(afterStop)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))
    }

    func testRunnerThatNeverAnswersQuarantinesTheDevice() async throws {
        let probe = FakeProbe()
        let fake = try FakeXcrun()
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let backend = RealSimulatorBackend(
            paths: paths, xcrun: fake.executable, runner: try runnerSetup(paths, probe: probe), bootTimeout: 20)
        let manager = manager(backend, paths: paths, policy: ReadinessPolicy(timeout: 0.3, pollInterval: 0.05))
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let quarantined = try await manager.start(created.id)
        XCTAssertEqual(quarantined.state, .quarantined)
        XCTAssertTrue(try XCTUnwrap(quarantined.lastError).contains("UI runner did not answer"))
        let detail = try XCTUnwrap(quarantined.lastError)
        XCTAssertTrue(detail.contains("handshake") || detail.contains("Waiting for Xcode"))
        XCTAssertFalse(detail.contains("DEVICELAB_RUNNER_READY"))
        XCTAssertFalse(detail.contains(try XCTUnwrap(probe.endpoints.first).token))
        // The screen still works on a quarantined device, and it can be stopped.
        _ = try await manager.frame(created.id)
        let unavailable = try await manager.runnerEndpoint(created.id)
        XCTAssertNil(unavailable, "A live process alone must not authorize a guest endpoint")
        probe.setAnswering(true)
        let recovered = try await manager.runnerEndpoint(created.id)
        XCTAssertNotNil(recovered, "A late hello can still recover the bridge")
        let stopped = try await manager.stop(created.id)
        XCTAssertEqual(stopped.state, .stopped)
        // A start from quarantine works once the runner answers.
        let again = try await manager.start(created.id)
        XCTAssertEqual(again.state, .running)
        _ = try await manager.stop(created.id)
    }

    func testRunnerWhoseXcodebuildExitsReportsItsOutput() async throws {
        let probe = FakeProbe()
        let fake = try FakeXcrun()
        try fake.set("runner_exit", "70")
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let backend = RealSimulatorBackend(
            paths: paths, xcrun: fake.executable, runner: try runnerSetup(paths, probe: probe), bootTimeout: 20)
        let manager = manager(backend, paths: paths, policy: ReadinessPolicy(timeout: 0.5, pollInterval: 0.05))
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let result = try await manager.start(created.id)
        XCTAssertEqual(result.state, .quarantined)
        XCTAssertTrue(try XCTUnwrap(result.lastError).contains("Unable to find a device"), "\(String(describing: result.lastError))")
        let state = try await backend.readiness(udid: try XCTUnwrap(created.simulatorUDID))
        XCTAssertTrue(state.runnerExited)
        XCTAssertTrue(state.isUsable)
        XCTAssertFalse(state.isReady)
        probe.setAnswering(true)
        let endpoint = try await manager.runnerEndpoint(created.id)
        XCTAssertNil(endpoint)
        let files = try FileManager.default.contentsOfDirectory(atPath: paths.runDirectory.path)
        XCTAssertTrue(files.isEmpty, "Remove the token-bearing copy even when xcodebuild fails")
        _ = try await manager.stop(created.id)
    }

    // MARK: Frames and input

    func testFramesFallBackToScreenshotWithoutTheBridge() async throws {
        let (fake, _, backend) = try make()
        let udid = try await backend.create(name: "Phone", spec: Fixtures.spec)
        try await backend.boot(udid: udid)
        let frame = try await backend.frame(udid: udid, request: FrameRequest(format: .png))
        XCTAssertEqual(frame.format, .png)
        XCTAssertEqual(frame.width, 1024)
        XCTAssertEqual(frame.height, 2048)
        let jpeg = try await backend.frame(udid: udid, request: FrameRequest())
        XCTAssertEqual(jpeg.format, .jpeg)
        XCTAssertEqual(jpeg.width, 8)
        XCTAssertEqual(jpeg.height, 16)
        XCTAssertEqual(fake.simctlCommands.filter { $0 == "io" }.count, 2)
        // Input has no public API: without the bridge it says so.
        do {
            try await backend.touch(udid: udid, phase: .down, x: 0.5, y: 0.5)
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .unavailable = error else { return XCTFail("\(error)") }
        }
    }

    func testFramesAndInputGoThroughTheBridge() async throws {
        let io = FakeIO()
        let (fake, paths, backend) = try make(io: io)
        let udid = try await backend.create(name: "Phone", spec: Fixtures.spec)
        try await backend.boot(udid: udid)
        let frame = try await backend.frame(udid: udid, request: FrameRequest(format: .jpeg, quality: 0.5, maxWidth: 400))
        XCTAssertEqual(frame.data, Data([1, 2, 3]))
        try await backend.touch(udid: udid, phase: .down, x: 0.25, y: 2)  // clamped to 0...1
        try await backend.touch(udid: udid, phase: .up, x: 0.25, y: 1)
        try await backend.key(udid: udid, usage: 4, down: true)
        try await backend.button(udid: udid, button: .home, down: true)
        XCTAssertEqual(io.events, [
            "open \(udid) \(paths.deviceSet.path)", "frame jpeg", "touch down 0.25 1.0", "touch up 0.25 1.0", "key 4 true",
            "button home true",
        ])
        XCTAssertEqual(io.opened.count, 1, "one session per device")
        XCTAssertEqual(fake.simctlCommands.filter { $0 == "io" }.count, 0)
    }

    func testUnsupportedXcodeFailsCleanlyForInputAndFallsBackForFrames() async throws {
        let io = FakeIO()
        let (fake, _, backend) = try make(io: io)
        try fake.set("xcode_version", "14.3")
        let udid = try await backend.create(name: "Phone", spec: Fixtures.spec)
        try await backend.boot(udid: udid)
        do {
            try await backend.touch(udid: udid, phase: .down, x: 0.5, y: 0.5)
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .unsupportedXcode(let why) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.description.hasPrefix("unsupported Xcode version"), error.description)
            XCTAssertTrue(why.contains("14.3"), why)
        }
        XCTAssertEqual(io.opened, [], "the private API is never reached on an unsupported Xcode")
        let frame = try await backend.frame(udid: udid, request: FrameRequest())
        XCTAssertEqual(frame.width, 8)
    }

    func testManagerRefusesScreenAndInputOnAStoppedDevice() async throws {
        let (_, paths, backend) = try make()
        let manager = manager(backend, paths: paths)
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        do {
            _ = try await manager.frame(created.id)
            XCTFail("expected an error")
        } catch let error as BackendError {
            XCTAssertEqual(error, .failed("the device is stopped, not running"))
        }
    }
}
