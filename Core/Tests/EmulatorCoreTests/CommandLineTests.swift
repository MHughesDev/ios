import EmulatorCore
import Foundation
import XCTest

final class CommandLineTests: XCTestCase {
    func testTokenFilesIgnoreExactlyOneLFOrCRLF() throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("control-token")
        for length in [22, 32, 256] {
            let token = String(repeating: "x", count: length - 1) + "_"
            for suffix in ["", "\n", "\r\n"] {
                try Data((token + suffix).utf8).write(to: file)
                XCTAssertEqual(try HeadlessLauncher.token(environment: [:], tokenFile: file.path), token)
            }
            for suffix in ["\r", "\n\n", "\r\n\r\n", " "] {
                try Data((token + suffix).utf8).write(to: file)
                XCTAssertThrowsError(try HeadlessLauncher.token(environment: [:], tokenFile: file.path))
            }
        }
    }

    func testParse() {
        XCTAssertEqual(EmulatorCommand.parse(["--version"]), .version)
        XCTAssertEqual(EmulatorCommand.parse(["-V"]), .version)
        XCTAssertEqual(EmulatorCommand.parse(["--help"]), .help)
        XCTAssertEqual(EmulatorCommand.parse(["--protocols"]), .protocols)
        XCTAssertEqual(EmulatorCommand.parse(["--headless"]), .headless(HeadlessOptions()))
        XCTAssertEqual(EmulatorCommand.parse([]), .usageError("no option given"))
        XCTAssertEqual(EmulatorCommand.parse(["--gui"]), .usageError("unknown option --gui"))
        XCTAssertEqual(EmulatorCommand.parse(["--headless", "--version"]), .usageError("give one option"))
        XCTAssertEqual(EmulatorCommand.parse(["--headless", "--protocols"]), .usageError("give one option"))
    }

    func testHeadlessOptions() {
        XCTAssertEqual(
            EmulatorCommand.parse(["--headless", "--data-dir", "/d", "--token-file", "/t", "--port", "5000"]),
            .headless(HeadlessOptions(dataDirectory: "/d", tokenFile: "/t", port: 5000)))
        XCTAssertEqual(
            EmulatorCommand.parse(["--data-dir=/d", "--headless", "--port=0"]),
            .headless(HeadlessOptions(dataDirectory: "/d", tokenFile: nil, port: 0)))
        for bad in [["--headless", "--port", "x"], ["--headless", "--port", "70000"], ["--headless", "--port"], ["--headless", "--data-dir"]] {
            guard case .usageError = EmulatorCommand.parse(bad) else { return XCTFail("\(bad) must be a usage error") }
        }
        // The options go with --headless; the token is never an option.
        guard case .usageError = EmulatorCommand.parse(["--data-dir", "/d", "--version"]) else { return XCTFail() }
        guard case let .usageError(message) = EmulatorCommand.parse(["--headless", "--token", "abc"]) else { return XCTFail() }
        XCTAssertTrue(message.contains("DEVICELAB_EMU_TOKEN"))
        guard case .usageError = EmulatorCommand.parse(["--headless", "--headless"]) else { return XCTFail("a repeated option") }
    }

    func testVersionLineNamesTheProtocol() {
        XCTAssertEqual(EmulatorCommand.versionLine, "ios-emulator \(EmulatorVersion.current) devicelab-emu/1")
    }

    func testProtocolsLineIsTheSpecsJSON() throws {
        let line = EmulatorCommand.protocolsLine
        XCTAssertFalse(line.contains("\n"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(object["name"] as? String, "ios-emulator")
        XCTAssertEqual(object["version"] as? String, EmulatorVersion.current)
        XCTAssertEqual(object["protocols"] as? [String], ["devicelab-emu/1"])
        XCTAssertEqual(object.count, 3)
        XCTAssertEqual(EmulatorControlProtocol.name, "devicelab-emu/1")
        XCTAssertTrue(EmulatorControlProtocol.implemented)
    }

    func testEveryControlHasATitleAndSymbol() {
        for control in DeviceControl.allCases {
            XCTAssertFalse(control.title.isEmpty)
            XCTAssertFalse(control.symbol.isEmpty)
        }
    }
}
