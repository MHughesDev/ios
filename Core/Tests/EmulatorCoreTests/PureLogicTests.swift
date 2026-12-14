@testable import EmulatorCore
import XCTest

final class PureLogicTests: XCTestCase {
    func testXcodeVersionParse() {
        XCTAssertEqual(XcodeVersion.parse("Xcode 16.4\nBuild version 16F6\n"), XcodeVersion(major: 16, minor: 4, build: "16F6"))
        XCTAssertEqual(XcodeVersion.parse("Xcode 15.0.1\nBuild version 15A507"), XcodeVersion(major: 15, minor: 0, patch: 1, build: "15A507"))
        XCTAssertEqual(XcodeVersion.parse("Xcode 26"), XcodeVersion(major: 26))
        XCTAssertNil(XcodeVersion.parse(""))
        XCTAssertNil(XcodeVersion.parse("xcode-select: error: tool 'xcodebuild' requires Xcode"))
        XCTAssertEqual(XcodeVersion(major: 16, minor: 4, build: "16F6").description, "16.4 (16F6)")
    }

    func testVersionGuard() throws {
        XCTAssertNoThrow(try XcodeSupport.check(XcodeVersion(major: 16, minor: 4)))
        XCTAssertNoThrow(try XcodeSupport.check(XcodeVersion(major: 15)))
        for bad in [XcodeVersion(major: 14, minor: 3), XcodeVersion(major: 27)] {
            XCTAssertThrowsError(try XcodeSupport.check(bad)) { error in
                XCTAssertEqual((error as? BackendError)?.description.hasPrefix("unsupported Xcode version: Xcode \(bad.major)"), true)
            }
        }
        XCTAssertThrowsError(try XcodeSupport.check(nil)) { error in
            guard case .unsupportedXcode = error as? BackendError else { return XCTFail("\(error)") }
        }
    }

    func testReadinessMapping() {
        XCTAssertFalse(Readiness(stage: .booted).isUsable)
        XCTAssertTrue(Readiness(stage: .springBoard).isReady)
        XCTAssertFalse(Readiness(stage: .springBoard, runnerRequired: true).isReady)
        XCTAssertTrue(Readiness(stage: .springBoard, runnerRequired: true).isUsable)
        XCTAssertTrue(Readiness(stage: .runner, runnerRequired: true).isReady)
        XCTAssertLessThan(Readiness.Stage.booted, Readiness.Stage.runner)
    }

    func testSimctlParsing() throws {
        let runtimes = try SimctlParser.runtimes(Data(#"{"runtimes":[{"identifier":"x.iOS-9","version":"9.0","isAvailable":true}]}"#.utf8))
        XCTAssertTrue(runtimes[0].isIOS, "a runtime without a platform is read from its identifier")
        let types = try SimctlParser.deviceTypes(Data(#"{"devicetypes":[{"identifier":"a","name":"iPad Pro"},{"identifier":"b","name":"Watch"}]}"#.utf8))
        XCTAssertEqual(types.map(\.family), [.pad, nil])
        let devices = try SimctlParser.devices(Data(#"{"devices":{"rt":[{"udid":"U","name":"N","state":"Booted"}]}}"#.utf8))
        XCTAssertEqual(devices, [SimctlDevice(udid: "U", name: "N", state: "Booted", runtimeIdentifier: "rt", isAvailable: true)])
        XCTAssertThrowsError(try SimctlParser.runtimes(Data("[]".utf8)))
        XCTAssertEqual(SimctlParser.versionKey("18.4.1"), [18, 4, 1])
    }

    func testImageSize() {
        XCTAssertNil(ImageSize.read(Data()))
        XCTAssertNil(ImageSize.read(Data("GIF89a".utf8)))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 4, 0, 0, 0, 8, 0])
        XCTAssertEqual(ImageSize.read(png)?.width, 1024)
        XCTAssertEqual(ImageSize.read(png)?.height, 2048)
    }

    func testEmulatorPaths() {
        let paths = EmulatorPaths.current(environment: ["IOS_EMULATOR_HOME": "/tmp/emu"])
        XCTAssertEqual(paths.dataDirectory.path, "/tmp/emu")
        XCTAssertEqual(paths.devices.path, "/tmp/emu/Devices")
        XCTAssertEqual(paths.deviceSet.path, "/tmp/emu/DeviceSet")
        XCTAssertEqual(paths.runnerDirectory.path, "/tmp/emu/Runner")
        XCTAssertEqual(paths.runDirectory.path, "/tmp/emu/Run")
    }

    func testLoopbackPortAndToken() throws {
        let port = try LoopbackPort.free()
        XCTAssertTrue((1024...65535).contains(port))
        let token = RunnerToken.make()
        XCTAssertGreaterThanOrEqual(token.count, 22)
        XCTAssertNil(token.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
        XCTAssertNotEqual(token, RunnerToken.make())
    }

    func testBundleIdentifierValidation() {
        XCTAssertNoThrow(try BundleIdentifier.validate("com.apple.mobilesafari"))
        XCTAssertThrowsError(try BundleIdentifier.validate("-x"))
        XCTAssertThrowsError(try BundleIdentifier.validate("a b"))
    }

    // MARK: Runner artifact

    func testArtifactLoadAndRejects() throws {
        let root = try RunnerFixture.make()
        let artifact = try RunnerArtifact.load(directory: root)
        XCTAssertEqual(artifact.manifest.version, "0.1.0")
        XCTAssertEqual(try artifact.apps().map(\.lastPathComponent), ["RunnerHost.app", "RunnerUITests-Runner.app"])

        XCTAssertThrowsError(try RunnerArtifact.load(directory: try RunnerFixture.make(protocolName: "devicelab-guest/2")))
        XCTAssertThrowsError(try RunnerArtifact.load(directory: try Fixtures.temporaryDirectory()))
        try FileManager.default.removeItem(at: root.appendingPathComponent("DeviceLabRunner.xctestrun"))
        XCTAssertThrowsError(try RunnerArtifact.load(directory: root))
    }

    func testArtifactLocationOrderAndNewestVersion() throws {
        let data = try Fixtures.temporaryDirectory()
        let paths = EmulatorPaths(dataDirectory: data)
        // Nothing installed: the error lists where it looked.
        XCTAssertThrowsError(try RunnerArtifact.locate(environment: [:], paths: paths, resources: nil)) { error in
            guard case .notFound(let searched) = error as? RunnerArtifactError else { return XCTFail("\(error)") }
            XCTAssertTrue(searched.contains(paths.runnerDirectory.path))
        }
        // Several versions in the data dir: the newest wins (1.10.0 is newer than 1.9.0).
        for version in ["1.9.0", "1.10.0"] {
            _ = try RunnerFixture.make(
                in: paths.runnerDirectory.appendingPathComponent("devicelab-ios-runner-\(version)-iphonesimulator"), version: version)
        }
        XCTAssertEqual(try RunnerArtifact.locate(environment: [:], paths: paths, resources: nil).manifest.version, "1.10.0")
        // The environment variable comes first.
        let explicit = try RunnerFixture.make(version: "0.0.1")
        let chosen = try RunnerArtifact.locate(environment: ["IOS_EMULATOR_RUNNER": explicit.path], paths: paths, resources: nil)
        XCTAssertEqual(chosen.manifest.version, "0.0.1")
    }

    func testPrivateXCTestRunForBothFormats() throws {
        let environment = ["DEVICELAB_RUNNER_TOKEN": "t", "DEVICELAB_RUNNER_PORT": "5000"]
        let v1: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 1], "Target": ["Path": "__TESTROOT__/a"],
        ]
        let out1 = RunnerLauncher.rewrite(v1, testRoot: "/r", environment: environment)
        let target = try XCTUnwrap(out1["Target"] as? [String: Any])
        XCTAssertEqual(target["Path"] as? String, "/r/a")
        XCTAssertEqual(target["EnvironmentVariables"] as? [String: String], environment)
        XCTAssertNil((out1["__xctestrun_metadata__"] as? [String: Any])?["EnvironmentVariables"])

        let v2: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 2],
            "TestConfigurations": [["Name": "c", "TestTargets": [["BlueprintName": "t", "Path": "__TESTROOT__/b"]]]],
        ]
        let out2 = RunnerLauncher.rewrite(v2, testRoot: "/r", environment: environment)
        let configurations = try XCTUnwrap(out2["TestConfigurations"] as? [[String: Any]])
        let targets = try XCTUnwrap(configurations[0]["TestTargets"] as? [[String: Any]])
        XCTAssertEqual(targets[0]["EnvironmentVariables"] as? [String: String], environment)
        XCTAssertEqual(targets[0]["Path"] as? String, "/r/b")
    }
}
