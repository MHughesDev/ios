import EmulatorCore
import XCTest

/// IOS-E8: the one store observer the phone window and the device manager share, and what the phone window does with
/// a rename or a delete from the device manager.
final class DeviceRosterTests: XCTestCase {
    private func record(_ name: String, state: DeviceState = .stopped) -> DeviceRecord {
        DeviceRecord(name: name, spec: Fixtures.spec, state: state)
    }

    func testSelectedDeviceAndLiveStateChanges() {
        let a = record("First", state: .running)
        var b = record("Last")
        b.simulatorUDID = "B"
        XCTAssertEqual(PhoneFollow.preferred(in: [a, b], lastID: b.id), b)
        XCTAssertEqual(PhoneFollow.preferred(in: [a, b], lastID: UUID()), a)
        XCTAssertEqual(DeviceRow(record: b, runtimeMissing: false).openTitle, "Start")
        XCTAssertNil(DeviceRow(record: b, runtimeMissing: true).openTitle)
        b.state = .running
        let changes: [DeviceChange] = [.stateChanged(id: b.id, state: .running)]
        XCTAssertEqual(PhoneFollow.react(to: changes, following: b.id, remaining: [a, b]), .switchTo(b))
        XCTAssertEqual(PhoneFollow.react(to: changes, following: a.id, remaining: [a, b]), .nothing)
        let row = DeviceRow(record: b, runtimeMissing: false)
        XCTAssertTrue(row.canStopInWindow)
        XCTAssertEqual(row.openTitle, "Open")
        b.state = .quarantined
        XCTAssertEqual(DeviceRow(record: b, runtimeMissing: false).openTitle, "Retry")
    }

    func testDiffNamesWhatChanged() {
        var a = record("A"), b = record("B"), c = record("C")
        let before = [a, b]
        a.name = "A2"
        b.state = .running
        c.createdAt = Date()
        XCTAssertEqual(DeviceChange.diff(old: before, new: [a, b, c]), [
            .renamed(id: a.id, name: "A2"), .stateChanged(id: b.id, state: .running), .added(c),
        ])
        XCTAssertEqual(DeviceChange.diff(old: [a, b], new: [b]), [.removed(id: a.id)])
        XCTAssertEqual(DeviceChange.diff(old: [a], new: [a]), [])
    }

    func testThePhoneFollowsARenameAndADelete() {
        let shown = record("Phone", state: .running), other = record("Other")
        XCTAssertEqual(PhoneFollow.react(to: [.renamed(id: shown.id, name: "Work")], following: shown.id, remaining: [shown, other]),
                       .rename("Work"))
        XCTAssertEqual(PhoneFollow.react(to: [.renamed(id: other.id, name: "x")], following: shown.id, remaining: [shown, other]),
                       .nothing)
        XCTAssertEqual(PhoneFollow.react(to: [.removed(id: shown.id)], following: shown.id, remaining: [other]), .switchTo(other))
        XCTAssertEqual(PhoneFollow.react(to: [.removed(id: shown.id)], following: shown.id, remaining: []), .noDevice)
        XCTAssertEqual(
            PhoneFollow.react(to: [.renamed(id: shown.id, name: "x"), .removed(id: shown.id)], following: shown.id, remaining: []),
            .noDevice)
        XCTAssertEqual(PhoneFollow.react(to: [.removed(id: other.id)], following: shown.id, remaining: [shown]), .nothing)
        XCTAssertEqual(PhoneFollow.react(to: [.removed(id: other.id)], following: nil, remaining: []), .nothing)
    }

    /// One manager (the device manager's), one observer: the phone window's subscription sees the rename and the delete.
    func testOneObserverSeesRenameAndDeleteFromTheManager() async throws {
        let store = DeviceStore(directory: try Fixtures.temporaryDirectory())
        let manager = DeviceManager(store: store, backend: StubSimulatorBackend())
        let created = try await manager.create(name: "Phone", spec: Fixtures.spec)
        let observer = DeviceStoreObserver(store: store, interval: 0.05)
        let phone = await observer.changes()
        let manage = await observer.changes()  // a second subscriber: the device manager window

        _ = try await manager.rename(created.id, to: "Work phone")
        let renamed = await observer.poll()
        XCTAssertEqual(renamed, [.renamed(id: created.id, name: "Work phone")])
        var phoneIterator = phone.makeAsyncIterator(), manageIterator = manage.makeAsyncIterator()
        let seenByPhone = await phoneIterator.next(), seenByManager = await manageIterator.next()
        XCTAssertEqual(seenByPhone, renamed)
        XCTAssertEqual(seenByManager, renamed)

        try await manager.delete(created.id)
        let deleted = await observer.poll()
        XCTAssertEqual(deleted, [.removed(id: created.id)])
        let next = await phoneIterator.next()
        XCTAssertEqual(next, deleted)
        let remaining = try await manager.devices()
        XCTAssertEqual(PhoneFollow.react(to: deleted, following: created.id, remaining: remaining), .noDevice)
    }
}
