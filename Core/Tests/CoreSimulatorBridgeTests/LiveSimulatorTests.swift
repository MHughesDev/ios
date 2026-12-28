#if os(macOS)
import CoreGraphics
import CoreSimulatorBridge
import EmulatorCore
import Foundation
import ImageIO
import XCTest

/// Opt in with scripts/smoke-simulator.py. The parent process owns the temporary
/// directory, timeout and fallback cleanup, even if the private bridge crashes.
final class LiveSimulatorTests: XCTestCase {
    func testStandaloneBootAndTap() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let workspace = env["IOS_EMULATOR_SMOKE_ROOT"] else {
            throw XCTSkip("Opt in with python3 scripts/smoke-simulator.py on a Mac.")
        }
        let root = URL(fileURLWithPath: workspace, isDirectory: true)
        let paths = EmulatorPaths(dataDirectory: root.appendingPathComponent("standalone"))
        // Never adopt an existing device set, including on a second invocation.
        try FileManager.default.createDirectory(at: paths.dataDirectory, withIntermediateDirectories: false)
        let backend = RealSimulatorBackend(paths: paths, io: SimulatorBridge.makeProvider())
        let manager = DeviceManager(store: DeviceStore(directory: paths.devices), backend: backend)
        let choices = try await manager.newDeviceOptions()
        print("LIVE_SIMULATOR_CATALOG_OK")
        let model = try XCTUnwrap(choices.defaultModel, "No simulator model in Xcode")
        let runtime = try XCTUnwrap(choices.defaultRuntime, "No installed iOS runtime")
        let record = try await manager.create(model: model, runtime: runtime, name: "Desktop smoke")
        print("LIVE_SIMULATOR_CREATE_OK")
        let udid = try XCTUnwrap(record.simulatorUDID)
        let opened = try await manager.openInWindow(record.id)
        guard opened.state == .running else {
            return XCTFail("Standalone boot failed. \(opened.lastError ?? opened.state.rawValue)")
        }
        print("LIVE_SIMULATOR_WINDOW_OK")
        let readiness = try await backend.readiness(udid: udid)
        XCTAssertEqual(readiness.stage, .springBoard)
        XCTAssertFalse(readiness.runnerRequired)
        let controlled = try await manager.controlDevices()
        XCTAssertTrue(controlled.isEmpty, "A local device leaked into DeviceLab's list")
        print("LIVE_SIMULATOR_BOOT_OK")
        let bundle = try await manager.installAndLaunchInWindow(root.appendingPathComponent("TapProbe.app"), on: record.id)
        XCTAssertEqual(bundle, "org.devicelab.smoke.tap")
        try await waitForColor(.red, manager: manager, id: record.id)
        print("LIVE_SIMULATOR_FRAME_OK")
        try await manager.touch(record.id, phase: .down, x: 0.5, y: 0.5)
        try await Task.sleep(nanoseconds: 80_000_000)
        try await manager.touch(record.id, phase: .up, x: 0.5, y: 0.5)
        print("LIVE_SIMULATOR_INPUT_SENT")
        try await waitForColor(.green, manager: manager, id: record.id)
        let stopped = try await manager.stopInWindow(record.id)
        XCTAssertEqual(stopped.state, .stopped)
        try await manager.delete(record.id)
        let remaining = try await manager.devices()
        XCTAssertTrue(remaining.isEmpty)
        print("LIVE_SIMULATOR_TAP_OK")

        // Optional. Run the real launcher and require an authenticated reply.
        // A quarantined device is never reported as an automation success.
        if let runner = env["IOS_EMULATOR_SMOKE_RUNNER"] {
            let setup = try RealSimulatorBackend.runnerSetup(
                paths: paths, environment: ["IOS_EMULATOR_RUNNER": runner], resources: nil
            ).get()
            let service = RealSimulatorBackend(paths: paths, io: SimulatorBridge.makeProvider(), runner: setup)
            let lab = DeviceManager(store: DeviceStore(directory: paths.devices), backend: service)
            let spec = try choices.spec(model: model, runtime: runtime)
            let control = ControlInfo(
                deviceID: UUID().uuidString, imageID: runtime.identifier, modelID: model.identifier,
                cpus: 2, memoryMB: 2048, diskGB: 16)
            let token = RunnerToken.make()
            let device = try await lab.create(name: "Runner smoke", spec: spec, control: control, guestToken: token)
            let simulator = try XCTUnwrap(device.simulatorUDID)
            let active = try await lab.start(device.id)
            guard active.state == .running else {
                return XCTFail("Private runner did not start (\(active.state.rawValue)). Check Xcode destination support.")
            }
            let status = try await service.readiness(udid: simulator)
            XCTAssertEqual(status.stage, .runner)
            let endpoint = await service.runnerEndpoint(udid: simulator)
            XCTAssertTrue(endpoint?.token == token, "Runner did not use the requested guest credential")
            _ = try await lab.stop(device.id)
            try await lab.delete(device.id)
            print("LIVE_SIMULATOR_RUNNER_OK")
        }
    }

    private enum Color { case red, green }

    /// Check decoded pixels from the actual frame path. A successful HID call
    /// alone does not establish that the simulator received a touch.
    private func waitForColor(_ expected: Color, manager: DeviceManager, id: UUID) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            let frame = try await manager.frame(id, request: FrameRequest(format: .png, maxWidth: 320))
            if let source = CGImageSourceCreateWithData(frame.data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                let context = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue)
            {
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let rgba = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                let dominant = expected == .red ? 0 : 1
                if rgba[dominant] > 180 && rgba[1 - dominant] < 90 && rgba[2] < 90 { return }
            }
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        throw BackendError.failed("No \(expected) test-app frame appeared within 30 seconds.")
    }
}
#endif
