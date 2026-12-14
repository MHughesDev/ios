import EmulatorCore
import XCTest

final class CommandLineTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(EmulatorCommand.parse(["--version"]), .version)
        XCTAssertEqual(EmulatorCommand.parse(["-V"]), .version)
        XCTAssertEqual(EmulatorCommand.parse(["--help"]), .help)
        XCTAssertEqual(EmulatorCommand.parse(["--headless"]), .headless)
        XCTAssertEqual(EmulatorCommand.parse([]), .usageError("no option given"))
        XCTAssertEqual(EmulatorCommand.parse(["--gui"]), .usageError("unknown option --gui"))
        XCTAssertEqual(EmulatorCommand.parse(["--headless", "--version"]), .usageError("give one option"))
    }

    func testVersionLineNamesTheProtocol() {
        XCTAssertEqual(EmulatorCommand.versionLine, "ios-emulator \(EmulatorVersion.current) devicelab-emu/1 (not implemented)")
    }

    func testControlServerIsANamedStub() async throws {
        let manager = DeviceManager(
            store: DeviceStore(directory: try Fixtures.temporaryDirectory()), backend: StubSimulatorBackend())
        do {
            try await EmulatorControlServer(manager: manager).serve()
            XCTFail("the stub must refuse")
        } catch let error as ControlServerError {
            XCTAssertEqual(error, .notImplemented)
        }
        XCTAssertEqual(EmulatorControlProtocol.name, "devicelab-emu/1")
        XCTAssertFalse(EmulatorControlProtocol.implemented)
    }

    func testEveryControlHasATitleAndSymbol() {
        for control in DeviceControl.allCases {
            XCTAssertFalse(control.title.isEmpty)
            XCTAssertFalse(control.symbol.isEmpty)
        }
    }
}
