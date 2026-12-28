import EmulatorCore
import Foundation
import XCTest

final class SpringBoardProbeTests: XCTestCase {
    /// Fail just the first SpringBoard probe. All other operations go through fake-xcrun.
    private actor ProbeRunner: CommandRunner {
        private let failure: BackendError
        private(set) var attempts = 0

        init(_ failure: BackendError) { self.failure = failure }

        func run(_ executable: String, arguments: [String], environment: [String: String]?, timeout: TimeInterval)
            async throws -> CommandResult
        {
            if arguments.count == 7, arguments[3] == "spawn", arguments.suffix(2).elementsEqual(["launchctl", "list"]) {
                attempts += 1
                if attempts == 1 { throw failure }
            }
            return try await SystemCommandRunner().run(
                executable, arguments: arguments, environment: environment, timeout: timeout)
        }

        nonisolated func start(_ executable: String, arguments: [String], environment: [String: String]?)
            throws -> any RunningProcess
        {
            throw BackendError.unavailable("This test never starts a guest runner")
        }
    }

    func testColdBootPollsAgainAfterSpringBoardProbeTimeout() async throws {
        let fake = try FakeXcrun()
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let runner = ProbeRunner(.failed("simctl spawn timed out after 30 s"))
        let backend = RealSimulatorBackend(paths: paths, commandRunner: runner, xcrun: fake.executable)
        let manager = DeviceManager(
            store: DeviceStore(directory: paths.devices), backend: backend,
            readiness: ReadinessPolicy(timeout: 5, pollInterval: 0.01))
        let device = try await manager.create(name: "Cold boot", spec: Fixtures.spec)
        let opened = try await manager.openInWindow(device.id)
        let attempts = await runner.attempts
        XCTAssertEqual(attempts, 2, "A timeout is pending, never ready")
        XCTAssertEqual(opened.state, .running)
        XCTAssertNil(opened.lastError)
        _ = try await manager.stopInWindow(device.id)
        try await manager.delete(device.id)
    }

    func testUnavailableToolFailsTheSpringBoardProbeImmediately() async throws {
        let failure = BackendError.unavailable("xcrun could not be launched")
        let runner = ProbeRunner(failure)
        let simctl = Simctl(runner: runner, xcrun: "/unused", deviceSet: try Fixtures.temporaryDirectory())
        do {
            _ = try await simctl.springBoardIsUp("device")
            XCTFail("An unavailable tool must not be treated as a pending boot")
        } catch let error as BackendError {
            XCTAssertEqual(error, failure)
        }
        let attempts = await runner.attempts
        XCTAssertEqual(attempts, 1)
    }
}
