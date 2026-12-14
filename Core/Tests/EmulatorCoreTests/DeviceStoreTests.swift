import EmulatorCore
import XCTest

final class DeviceStoreTests: XCTestCase {
    func testSaveLoadListRemove() throws {
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory().appendingPathComponent("Devices"))
        XCTAssertEqual(try store.list(), [])
        let first = DeviceRecord(name: "A", spec: Fixtures.spec, createdAt: Date(timeIntervalSince1970: 1))
        let second = DeviceRecord(name: "B", spec: Fixtures.spec, state: .stopped, simulatorUDID: "udid",
                                  createdAt: Date(timeIntervalSince1970: 2))
        try store.save(second)
        try store.save(first)
        XCTAssertEqual(try store.load(id: second.id), second)
        XCTAssertEqual(try store.list().map(\.name), ["A", "B"])
        try store.remove(id: first.id)
        XCTAssertNil(try store.load(id: first.id))
        XCTAssertEqual(try store.list().map(\.name), ["B"])
        try store.remove(id: first.id)  // removing twice is fine
    }

    func testUnreadableFilesAreSkipped() throws {
        let dir = try Fixtures.temporaryDirectory()
        let store = DeviceStore(directory: dir)
        try store.save(DeviceRecord(name: "ok", spec: Fixtures.spec))
        try Data("not json".utf8).write(to: dir.appendingPathComponent("broken.json"))
        XCTAssertEqual(try store.list().map(\.name), ["ok"])
    }

    func testDefaultDirectory() {
        XCTAssertEqual(
            DeviceStore.defaultDirectory(environment: ["IOS_EMULATOR_HOME": "/tmp/emu"]).path, "/tmp/emu/Devices")
        #if os(macOS)
        XCTAssertTrue(DeviceStore.defaultDirectory(environment: [:]).path
            .hasSuffix("Library/Application Support/iOS Emulator/Devices"))
        #else
        XCTAssertEqual(
            DeviceStore.defaultDirectory(environment: ["XDG_DATA_HOME": "/data"]).path, "/data/ios-emulator/devices")
        XCTAssertTrue(DeviceStore.defaultDirectory(environment: [:]).path.hasSuffix(".local/share/ios-emulator/devices"))
        #endif
    }
}
