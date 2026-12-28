import Foundation

/// The real backend: `xcrun simctl` in the emulator's private device set for devices and apps, the optional
/// `SimulatorIOProvider` (the `CoreSimulatorBridge` module) for frames and input, and the UI runner for readiness.
///
/// Never opens Simulator.app. Everything it runs is `xcrun` (`simctl`, `xcodebuild`); the tests run the same code
/// against a scripted fake `xcrun`.
public actor RealSimulatorBackend: SimulatorBackend {
    public struct RunnerSetup: Sendable {
        public var launcher: RunnerLauncher
        public var probe: any RunnerProbe

        public init(launcher: RunnerLauncher, probe: any RunnerProbe = HTTPRunnerProbe()) {
            self.launcher = launcher
            self.probe = probe
        }
    }

    private struct RunningRunner {
        let id = UUID()
        let endpoint: RunnerEndpoint
        let process: any RunningProcess
        let xctestrun: URL
        var answered = false
    }

    private let simctl: Simctl
    private let commandRunner: any CommandRunner
    private let xcrun: String
    private let deviceSet: URL
    private let io: (any SimulatorIOProvider)?
    private let bootTimeout: TimeInterval
    private var runnerSetup: RunnerSetup?
    private var runners: [String: RunningRunner] = [:]
    private var sessions: [String: any SimulatorIOSession] = [:]
    private var cachedXcode: XcodeVersion??

    public init(
        paths: EmulatorPaths = .current(), commandRunner: any CommandRunner = SystemCommandRunner(),
        xcrun: String = "/usr/bin/xcrun", io: (any SimulatorIOProvider)? = nil, runner: RunnerSetup? = nil,
        bootTimeout: TimeInterval = 300
    ) {
        self.deviceSet = paths.deviceSet
        self.commandRunner = commandRunner
        self.xcrun = xcrun
        self.simctl = Simctl(runner: commandRunner, xcrun: xcrun, deviceSet: paths.deviceSet)
        self.io = io
        self.runnerSetup = runner
        self.bootTimeout = bootTimeout
    }

    /// A runner setup from the located build, or nil with the reason when none is installed. The UI runner is
    /// optional: without one, devices are ready at SpringBoard.
    public static func runnerSetup(
        paths: EmulatorPaths = .current(), environment: [String: String] = ProcessInfo.processInfo.environment,
        resources: URL? = RunnerArtifact.bundleResources(), checkout: URL? = nil, probe: any RunnerProbe = HTTPRunnerProbe()
    ) -> Result<RunnerSetup, RunnerArtifactError> {
        do {
            let artifact = try RunnerArtifact.locate(
                environment: environment, paths: paths, resources: resources, checkout: checkout)
            return .success(RunnerSetup(launcher: RunnerLauncher(artifact: artifact, runDirectory: paths.runDirectory), probe: probe))
        } catch let error as RunnerArtifactError {
            return .failure(error)
        } catch {
            return .failure(.invalid("\(error)"))
        }
    }

    // MARK: Catalog

    public func catalog() async throws -> BackendCatalog {
        _ = try await xcodeVersion()
        let runtimes = try await simctl.runtimes()
            .filter { $0.isIOS && $0.isAvailable }.sorted(by: SimctlParser.newestFirst)
            .map { Runtime(identifier: $0.identifier, version: $0.version) }
        let models = try await simctl.deviceTypes().compactMap { type -> DeviceModel? in
            guard let family = type.family else { return nil }
            return DeviceModel(identifier: type.identifier, name: type.name, family: family)
        }
        return BackendCatalog(models: models, runtimes: runtimes)
    }

    // MARK: Devices

    public func create(name: String, spec: DeviceSpec) async throws -> String {
        try await simctl.create(name: name, deviceType: spec.model.identifier, runtime: spec.runtime.identifier)
    }

    public func boot(udid: String, guestToken: String?) async throws {
        try await simctl.boot(udid)
        try await simctl.bootstatus(udid, timeout: bootTimeout)
        guard let setup = runnerSetup else { return }
        try await startRunner(udid: udid, setup: setup, token: guestToken)
    }

    public func shutdown(udid: String) async throws {
        stopRunner(udid)
        sessions[udid] = nil
        try await simctl.shutdown(udid)
    }

    public func erase(udid: String) async throws {
        stopRunner(udid)
        sessions[udid] = nil
        try await simctl.erase(udid)
    }

    public func delete(udid: String) async throws {
        stopRunner(udid)
        sessions[udid] = nil
        try await simctl.delete(udid)
    }

    public func rename(udid: String, name: String) async throws {
        try await simctl.rename(udid, name: name)
    }

    public func clone(udid: String, name: String) async throws -> String {
        try await simctl.clone(udid, name: name)
    }

    // MARK: Readiness

    public func readiness(udid: String) async throws -> Readiness {
        let required = runnerSetup != nil
        let device = try await simctl.device(udid)
        guard device.state == "Booted" else {
            return Readiness(stage: .notBooted, runnerRequired: required, detail: "the simulator is \(device.state)")
        }
        guard try await simctl.springBoardIsUp(udid) else {
            return Readiness(stage: .booted, runnerRequired: required)
        }
        guard let setup = runnerSetup else { return Readiness(stage: .springBoard) }
        guard let runner = runners[udid] else {
            return Readiness(stage: .springBoard, runnerRequired: true, detail: "the UI runner was not started")
        }
        if runner.process.isRunning {
            let answered = await probeRunner(udid: udid, runner: runner, probe: setup.probe)
            guard runners[udid]?.id == runner.id else {
                return Readiness(stage: .springBoard, runnerRequired: true, detail: "the runner session changed")
            }
            if runner.process.isRunning {
                if answered { return Readiness(stage: .runner, runnerRequired: true) }
                // Surface the stage without copying raw logs, device paths or
                // the runner's port and credentials into the device record.
                let output = runner.process.outputTail
                let detail: String
                if output.contains("DEVICELAB_RUNNER_READY") {
                    detail = "The runner listener started but the guest handshake did not complete."
                } else if output.contains("testServe") && output.contains("started") {
                    detail = "XCTest started the runner test but its listener has not reported ready."
                } else if output.contains("destination specifier") || output.contains("Unable to find a device") {
                    detail = "Xcode could not resolve the destination specifier in the private device set."
                } else {
                    detail = "Waiting for Xcode to start the automation test on the private simulator."
                }
                return Readiness(stage: .springBoard, runnerRequired: true, detail: detail)
            }
        }
        try? FileManager.default.removeItem(at: runner.xctestrun)
        let tail = runner.process.outputTail.replacingOccurrences(of: runner.endpoint.token, with: "[redacted]")
        return Readiness(
            stage: .springBoard, runnerRequired: true,
            detail: "xcodebuild exited for the private device set" + (tail.isEmpty ? "" : ":\n\(tail)"),
            runnerExited: true)
    }

    private func probeRunner(udid: String, runner: RunningRunner, probe: any RunnerProbe) async -> Bool {
        let answered = await probe.isAnswering(runner.endpoint)
        // A concurrent stop or restart must never authorize the replacement session.
        guard runners[udid]?.id == runner.id else { return false }
        runners[udid]?.answered = answered
        return answered
    }

    public func runnerEndpoint(udid: String) async -> RunnerEndpoint? {
        guard let runner = runners[udid], let setup = runnerSetup, runner.process.isRunning else { return nil }
        if !runner.answered {
            // A slow runner may become available after quarantine.
            guard await probeRunner(udid: udid, runner: runner, probe: setup.probe) else { return nil }
        }
        guard runners[udid]?.id == runner.id, runner.process.isRunning else { return nil }
        return runner.endpoint
    }

    /// Launch in the private set only. An unsupported Xcode can reject this destination,
    /// in which case readiness records the failure and screen access stays available.
    private func startRunner(udid: String, setup: RunnerSetup, token: String?) async throws {
        stopRunner(udid)
        for app in try setup.launcher.artifact.apps() { try await simctl.install(app: app, udid: udid) }
        let endpoint = RunnerEndpoint(port: try LoopbackPort.free(), token: token ?? RunnerToken.make())
        let xctestrun = try setup.launcher.writePrivateXCTestRun(udid: udid, endpoint: endpoint)
        let arguments = setup.launcher.xcodebuildArguments(xctestrun: xctestrun, udid: udid, deviceSet: deviceSet)
        do {
            let process = try commandRunner.start(xcrun, arguments: arguments, environment: nil)
            runners[udid] = RunningRunner(endpoint: endpoint, process: process, xctestrun: xctestrun)
        } catch {
            try? FileManager.default.removeItem(at: xctestrun)
            throw error
        }
    }

    private func stopRunner(_ udid: String) {
        guard let runner = runners.removeValue(forKey: udid) else { return }
        runner.process.terminate()
        try? FileManager.default.removeItem(at: runner.xctestrun)
    }

    // MARK: Apps

    public func install(app: URL, udid: String) async throws { try await simctl.install(app: app, udid: udid) }
    public func launch(bundleID: String, udid: String) async throws { try await simctl.launch(bundleID: bundleID, udid: udid) }
    public func terminate(bundleID: String, udid: String) async throws {
        try await simctl.terminate(bundleID: bundleID, udid: udid)
    }

    // MARK: Screen and input

    /// The bridge's frames when it is available and supported; `simctl io screenshot` (slower) otherwise.
    public func frame(udid: String, request: FrameRequest) async throws -> Frame {
        do {
            return try await session(udid).frame(request)
        } catch BackendError.unsupportedXcode, BackendError.unavailable {
            return try await simctl.screenshot(udid, format: request.format)
        }
    }

    public func touch(udid: String, phase: TouchPhase, x: Double, y: Double) async throws {
        try await session(udid).touch(phase: phase, x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    public func key(udid: String, usage: UInt32, down: Bool) async throws {
        try await session(udid).key(usage: usage, down: down)
    }

    public func button(udid: String, button: HardwareButton, down: Bool) async throws {
        try await session(udid).button(button, down: down)
    }

    public func pasteboard(udid: String, text: String) async throws {
        try await simctl.pasteboardCopy(udid, text: text)
    }

    public func pasteboardText(udid: String) async throws -> String? {
        try await simctl.pasteboardText(udid)
    }

    // MARK: Extended controls (IOS-E5)

    public func setLocation(udid: String, _ point: Coordinate) async throws { try await simctl.setLocation(udid, point) }
    public func playRoute(udid: String, _ route: Route) async throws { try await simctl.startRoute(udid, route) }
    public func clearLocation(udid: String) async throws { try await simctl.clearLocation(udid) }
    public func setAppearance(udid: String, _ appearance: Appearance) async throws {
        try await simctl.setAppearance(udid, appearance)
    }
    public func setIncreasedContrast(udid: String, _ enabled: Bool) async throws {
        try await simctl.setIncreasedContrast(udid, enabled)
    }
    public func overrideStatusBar(udid: String, _ override: StatusBarOverride) async throws {
        try await simctl.overrideStatusBar(udid, override)
    }
    public func clearStatusBar(udid: String) async throws { try await simctl.clearStatusBar(udid) }
    public func pushNotification(udid: String, bundleID: String, payload: Data) async throws {
        try await simctl.push(udid, bundleID: bundleID, payload: payload)
    }
    public func setPermission(udid: String, bundleID: String, service: PrivacyService, action: PrivacyAction) async throws {
        try await simctl.setPermission(udid, bundleID: bundleID, service: service, action: action)
    }
    public func biometric(udid: String, kind: BiometricKind, action: BiometricAction) async throws {
        try await simctl.biometric(udid, kind: kind, action: action)
    }
    public func openURL(udid: String, url: String) async throws { try await simctl.openURL(udid, url) }
    public func shake(udid: String) async throws { try await simctl.shake(udid) }

    public func setOrientation(udid: String, _ orientation: PhoneOrientation) async throws {
        try await session(udid).setOrientation(orientation)
    }

    public func multiTouch(udid: String, phase: TouchPhase, points: [PhonePoint]) async throws {
        let clamped = points.map { PhonePoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
        try await session(udid).touches(phase: phase, points: clamped)
    }

    private func session(_ udid: String) async throws -> any SimulatorIOSession {
        if let existing = sessions[udid] { return existing }
        guard let io else {
            throw BackendError.unavailable("this build has no CoreSimulator bridge (macOS only)")
        }
        let xcode = try await xcodeVersion()
        try XcodeSupport.check(xcode)
        _ = try await simctl.device(udid)
        let opened = try io.openSession(deviceSet: deviceSet, udid: udid, xcode: xcode)
        sessions[udid] = opened
        return opened
    }

    public func xcodeVersion() async throws -> XcodeVersion? {
        if let cached = cachedXcode { return cached }
        let result = try await commandRunner.run(xcrun, arguments: ["xcodebuild", "-version"], environment: nil, timeout: 30)
        guard result.exitCode == 0 else {
            throw Simctl.error(for: result, command: "xcodebuild -version", udid: nil)
        }
        let parsed = XcodeVersion.parse(result.out)
        cachedXcode = .some(parsed)
        return parsed
    }
}
