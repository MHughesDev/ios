import CoreSimulatorBridge
import EmulatorCore
import XCTest

final class CoreSimulatorBridgeTests: XCTestCase {
    func testBridgeExistsOnlyOnMacOS() {
        #if os(macOS)
        XCTAssertTrue(SimulatorBridge.isSupportedPlatform)
        XCTAssertNotNil(SimulatorBridge.makeProvider())
        #else
        XCTAssertFalse(SimulatorBridge.isSupportedPlatform)
        XCTAssertNil(SimulatorBridge.makeProvider())
        #endif
    }

    #if os(macOS)
    private let deviceSet = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bridge-\(UUID().uuidString)")

    func testUnsupportedXcodeIsRefusedBeforeAnythingPrivateLoads() throws {
        let provider = CoreSimulatorIOProvider()
        for version in [XcodeVersion(major: 14, minor: 3), XcodeVersion(major: 99), nil] {
            XCTAssertThrowsError(try provider.openSession(deviceSet: deviceSet, udid: UUID().uuidString, xcode: version)) {
                guard case .unsupportedXcode = $0 as? BackendError else { return XCTFail("\($0)") }
            }
        }
        XCTAssertThrowsError(try CoreSimulatorIOProvider.probeFrameworks(xcode: XcodeVersion(major: 14)))
    }

    /// On a Mac with Xcode the private frameworks load and the classes and symbols are found. If a future Xcode
    /// moves one, this reports which, and `XcodeSupport.supportedMajors` is what to narrow.
    func testPrivateFrameworksLoadOnTheInstalledXcode() throws {
        let xcode = XcodeVersion.parse(try run("/usr/bin/xcrun", ["xcodebuild", "-version"]))
        try XCTSkipIf(xcode == nil, "no Xcode selected")
        do {
            let found = try CoreSimulatorIOProvider.probeFrameworks(xcode: xcode)
            XCTAssertEqual(found["core_simulator"], true, "\(found)")
            XCTAssertEqual(found["sim_service_context"], true, "\(found)")
        } catch let error as BackendError {
            // An Xcode outside the supported range must fail cleanly, not crash.
            guard case .unsupportedXcode = error else { return XCTFail("\(error)") }
        }
    }

    func testUnknownSimulatorFailsCleanly() throws {
        let xcode = XcodeVersion.parse(try run("/usr/bin/xcrun", ["xcodebuild", "-version"]))
        try FileManager.default.createDirectory(at: deviceSet, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: deviceSet) }
        XCTAssertThrowsError(try CoreSimulatorIOProvider().openSession(deviceSet: deviceSet, udid: UUID().uuidString, xcode: xcode))
    }

    private func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
    #endif
}

#if os(macOS)
/// Real `simctl` in a private set on a Mac (CI's macOS runner): create and delete a device without booting it.
final class RealSimctlTests: XCTestCase {
    func testCatalogCreateAndDeleteInAPrivateSet() async throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emu-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        let paths = EmulatorPaths(dataDirectory: data)
        let backend = RealSimulatorBackend(paths: paths)
        let catalog = try await backend.catalog()
        let runtime = try XCTUnwrap(catalog.runtimes.first, "no iOS runtime installed")
        let model = try XCTUnwrap(catalog.models.first { $0.family == .phone })
        let spec = DeviceSpec(model: model, runtime: runtime, display: Display(widthPixels: 1179, heightPixels: 2556, scale: 3))
        let udid = try await backend.create(name: "ios-emulator-ci", spec: spec)
        let readiness = try await backend.readiness(udid: udid)
        XCTAssertEqual(readiness.stage, .notBooted)
        try await backend.shutdown(udid: udid)  // already shut down: not an error
        try await backend.erase(udid: udid)
        try await backend.delete(udid: udid)
        do {
            try await backend.delete(udid: udid)
            XCTFail("the device should be gone")
        } catch let error as BackendError {
            XCTAssertEqual(error, .unknownSimulator(udid))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.deviceSet.path), "the private set is under the data dir")
    }
}
#endif
