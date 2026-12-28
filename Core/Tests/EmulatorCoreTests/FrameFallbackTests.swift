import EmulatorCore
import XCTest

final class FrameFallbackTests: XCTestCase {
    /// A booted simulator whose private surface appears after the first frame.
    private final class LateSurface: SimulatorIOProvider, SimulatorIOSession, @unchecked Sendable {
        private let lock = NSLock()
        private var waiting = true
        let input = FakeIO()

        func openSession(deviceSet: URL, udid: String, xcode: XcodeVersion?) throws -> any SimulatorIOSession {
            self
        }

        func frame(_ request: FrameRequest) throws -> Frame {
            lock.lock()
            defer { lock.unlock() }
            if waiting {
                waiting = false
                throw BackendError.unavailable("the simulator has no display surface yet")
            }
            return try input.frame(request)
        }

        func touch(phase: TouchPhase, x: Double, y: Double) throws { try input.touch(phase: phase, x: x, y: y) }
        func key(usage: UInt32, down: Bool) throws { try input.key(usage: usage, down: down) }
        func button(_ button: HardwareButton, down: Bool) throws { try input.button(button, down: down) }
    }

    func testHeadlessFrameFallsBackWithoutLosingInputOrPinningScreenshots() async throws {
        let fake = try FakeXcrun()
        let paths = EmulatorPaths(dataDirectory: try Fixtures.temporaryDirectory())
        let bridge = LateSurface()
        let backend = RealSimulatorBackend(paths: paths, xcrun: fake.executable, io: bridge, bootTimeout: 20)
        let udid = try await backend.create(name: "Late display", spec: Fixtures.spec)
        try await backend.boot(udid: udid)

        let first = try await backend.frame(udid: udid, request: FrameRequest(format: .png))
        XCTAssertEqual(first.format, .png)
        XCTAssertEqual(first.width, 1024)
        XCTAssertEqual(first.height, 2048)
        XCTAssertTrue(fake.calls.contains(["simctl", "--set", paths.deviceSet.path, "io", udid, "screenshot", "--type=png", "-"]))

        try await backend.touch(udid: udid, phase: .down, x: 0.5, y: 0.5)
        try await backend.touch(udid: udid, phase: .up, x: 0.5, y: 0.5)
        let next = try await backend.frame(udid: udid, request: FrameRequest())
        XCTAssertEqual(next.data, Data([1, 2, 3]))
        XCTAssertEqual(bridge.input.events, ["touch down 0.5 0.5", "touch up 0.5 0.5", "frame jpeg"])
        XCTAssertEqual(fake.simctlCommands.filter { $0 == "io" }.count, 1)
        try await backend.shutdown(udid: udid)
        try await backend.delete(udid: udid)
    }
}
