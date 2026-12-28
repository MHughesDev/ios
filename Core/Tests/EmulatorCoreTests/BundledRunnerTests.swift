import EmulatorCore
import Foundation
import XCTest

final class BundledRunnerTests: XCTestCase {
    func testBundledCheckIsExclusive() {
        XCTAssertEqual(EmulatorCommand.parse(["--check-bundled-runner"]), .checkBundledRunner)
        for extra in [["--headless"], ["--version"], ["--data-dir", "/tmp/data"], ["--protocols"]] {
            guard case .usageError = EmulatorCommand.parse(["--check-bundled-runner"] + extra)
            else { return XCTFail("Unexpected combination: \(extra)") }
        }
        guard case .usageError = EmulatorCommand.parse(["--check-bundled-runner=/tmp"]) else { return XCTFail() }
    }

    func testHeadlessFindsTheAppResourcesInsteadOfTheMacOSDirectory() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appendingPathComponent("iOS Emulator.app/Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let binary = macOS.appendingPathComponent("ios-emulator")
        try Data().write(to: binary)
        let resources = try XCTUnwrap(RunnerArtifact.bundleResources(mainBundleResources: macOS, executable: binary))
        XCTAssertEqual(resources.path, contents.resolvingSymlinksInPath().appendingPathComponent("Resources").path)
        XCTAssertThrowsError(try RunnerArtifact.bundled(resources: resources))
        let bundle = resources.appendingPathComponent("Runner/devicelab-ios-runner-1.0.0-iphonesimulator")
        _ = try RunnerFixture.make(in: bundle, version: "1.0.0")
        let shipped = try RunnerArtifact.bundled(resources: resources)
        XCTAssertEqual(shipped.manifest.version, "1.0.0")
        XCTAssertEqual(RunnerArtifact.bundleResources(mainBundleResources: root, executable: nil), root)
        XCTAssertEqual(RunnerArtifact.bundleResources(mainBundleResources: root, executable: root), root)
    }

    func testOnlyRunnerAndHostAreInstalledAndBothAreRequired() throws {
        let root = try RunnerFixture.make()
        defer { try? FileManager.default.removeItem(at: root) }
        let products = root.appendingPathComponent("Release-iphonesimulator")
        let extra = products.appendingPathComponent("Unrelated.app")
        try FileManager.default.createDirectory(at: extra, withIntermediateDirectories: true)
        let artifact = try RunnerArtifact.load(directory: root)
        XCTAssertEqual(try artifact.apps().map(\.lastPathComponent), ["RunnerHost.app", "RunnerUITests-Runner.app"])
        let plugin = products.appendingPathComponent("RunnerUITests-Runner.app/PlugIns/RunnerUITests.xctest")
        try FileManager.default.removeItem(at: plugin)
        XCTAssertThrowsError(try artifact.apps())
        XCTAssertThrowsError(try RunnerArtifact.load(directory: root))
        try FileManager.default.createSymbolicLink(at: plugin, withDestinationURL: extra)
        XCTAssertThrowsError(try RunnerArtifact.load(directory: root))
    }

    func testInvalidPlanAndRedirectedFilesAreRejected() throws {
        let root = try RunnerFixture.make()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appendingPathComponent("manifest.json")
        let valid = try String(contentsOf: manifest, encoding: .utf8)
        try valid.replacingOccurrences(of: "testServe", with: "testOther").write(to: manifest, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try RunnerArtifact.load(directory: root))
        try valid.write(to: manifest, atomically: true, encoding: .utf8)
        let plan = root.appendingPathComponent("DeviceLabRunner.xctestrun")
        let destination = root.appendingPathComponent("alternate.xctestrun")
        try FileManager.default.moveItem(at: plan, to: destination)
        try FileManager.default.createSymbolicLink(at: plan, withDestinationURL: destination)
        XCTAssertThrowsError(try RunnerArtifact.load(directory: root))
    }
}
