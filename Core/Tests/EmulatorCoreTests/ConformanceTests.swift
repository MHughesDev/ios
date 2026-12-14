import Foundation
import XCTest

@testable import EmulatorCore

/// Plays DeviceLab's `devicelab-emu/1` conformance vectors (Core/conformance/v1, pinned by
/// Core/conformance/DEVICELAB_SHA) against `EmulatorControlServer` over loopback TCP. The backend is
/// `FakeEmulatorBackend`: no simulator, so this runs on Linux. Everything above the backend is the real thing: the
/// framing, the check order, the lifecycle, the events, the frames WebSocket and the guest bridge.
final class ConformanceTests: XCTestCase {
    static let token = "conformance-control-token-0123456789"

    private func startServer(backend: FakeEmulatorBackend = FakeEmulatorBackend()) async throws -> (EmulatorControlServer, DeviceManager) {
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        let manager = DeviceManager(store: store, backend: backend, readiness: ReadinessPolicy(timeout: 5, pollInterval: 0.01))
        let server = EmulatorControlServer(manager: manager, configuration: .init(token: Self.token))
        try await server.start()
        return (server, manager)
    }

    func testThePinIsAFullSha() throws {
        let sha = try String(contentsOf: EmuConformance.root.appendingPathComponent("DEVICELAB_SHA"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(sha.range(of: "^[0-9a-f]{40}$", options: .regularExpression), "DEVICELAB_SHA: \(sha)")
    }

    func testTheVectorFilesAreWhatTheFormatSays() throws {
        let vectors = try EmuConformance.loadVectors()
        XCTAssertEqual(vectors.count, 174, "the pinned vectors changed: update this count with DEVICELAB_SHA")
        XCTAssertEqual(Set(vectors.map(\.area)).count, 14)
    }

    func testTheEmulatorPassesEveryApplicableVector() async throws {
        let (server, _) = try await startServer()
        defer { server.close() }
        let vectors = try EmuConformance.loadVectors()
        let target = EmuConformance.Target(port: server.port, token: Self.token)
        // Vectors are blocking socket conversations: run them off the cooperative threads.
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<(passed: [String], skipped: [String: String], failed: [String]), Never>) in
            DispatchQueue.global().async {
                var passed: [String] = [], failed: [String] = []
                var skipped: [String: String] = [:]
                for vector in vectors {
                    do {
                        try EmuConformance.run(vector, target: target)
                        passed.append(vector.name)
                    } catch let skip as EmuConformance.Skipped {
                        skipped[vector.name] = skip.description
                    } catch {
                        failed.append("\(vector.name): \(error)")
                    }
                }
                continuation.resume(returning: (passed, skipped, failed))
            }
        }
        for failure in outcome.failed { XCTFail(failure) }
        print("conformance: \(vectors.count) vectors: \(outcome.passed.count) played and passed, \(outcome.failed.count) failed, "
            + "\(outcome.skipped.count) skipped")
        for (name, why) in outcome.skipped.sorted(by: { $0.key < $1.key }) { print("conformance: skipped \(why)") }
        // Only a capability, a screen kind or a variable this emulator does not declare may skip a vector, plus the
        // one H.264 probe: this emulator offers JPEG only, and the vector says an endpoint without h264 skips it.
        for (name, why) in outcome.skipped {
            let gated = why.contains("capabilities not listed") || why.contains("capabilities listed") || why.contains("screens not served")
                || why.contains("screens served") || why.contains("variables that do not apply")
            XCTAssertTrue(gated || name == "frames-h264", "\(name) skipped for another reason: \(why)")
        }
        XCTAssertEqual(outcome.passed.count + outcome.skipped.count + outcome.failed.count, vectors.count)
        XCTAssertEqual(outcome.passed.count, 174 - Self.expectedSkips.count, "skipped: \(outcome.skipped.keys.sorted())")
        XCTAssertEqual(Set(outcome.skipped.keys), Self.expectedSkips)
    }

    /// The vectors this emulator does not play, and why: it declares no pointer, no snapshots, no `set_display`, no
    /// `set_rotation`, no `set_network`, no rfb screen and no interactive image, and it offers no H.264.
    static let expectedSkips: Set<String> = {
        var names: Set<String> = [
            // set_display (every model's display is fixed), set_rotation
            "set-display-running", "set-display-stopped", "set-display-out-of-range", "set-rotation-90", "set-rotation-bad",
            "set-rotation-stopped",
            // set_network: simctl cannot shape a simulator's network, so it is not declared (NetworkConditions). And
            // control-unsupported, which needs set_location to be absent: set_location is declared here, and the
            // unsupported answer is tested for set_network in ExtendedControlsProtocolTests.
            "set-network-accepted", "set-network-unknown-preset", "control-unsupported",
            // input_pointer
            "pointer-click",
            // snapshots
            "snapshot-round-trip", "snapshot-save-replaces", "snapshot-while-running", "snapshot-live", "snapshot-restore-unknown",
            "snapshot-bad-name",
            // rfb screens, interactive images, resizable displays
            "rfb-descriptor-and-auth", "rfb-is-the-default", "screen-kind-not-served-rfb_",
            "setup-interactive", "setup-reset-before-done", "display-over-max", "smaller-display-applied",
            // limits are null (cpus, memory, disk): no bound to go over or under; the served kind list has no unserved kind to probe
            "cpus-over-max", "memory-over-max", "disk-under-min", "screen-kind-not-served",
            // revision 1.1's "emulator without it answers unsupported" vectors: this one declares all three
            "open-url-unsupported", "set-location-route-unsupported", "set-orientation-unsupported",
            // every model lists all six buttons now (shake included), so there is no button a model lacks
            "button-the-model-lacks",
            // the one H.264 probe
            "frames-h264",
        ]
        names.remove("screen-kind-not-served-rfb_")
        return names
    }()
}
