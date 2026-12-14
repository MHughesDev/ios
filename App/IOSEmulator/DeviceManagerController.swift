import AppKit
import CoreSimulatorBridge
import EmulatorCore
import SwiftUI

/// What the device manager window shows and does. A client of `DeviceManager` (EmulatorCore), like the phone window:
/// every rule (names, which action a state allows, what a new device can be made of) lives in the core.
@MainActor
final class DeviceManagerController: ObservableObject {
    @Published private(set) var rows: [DeviceRow] = []
    @Published private(set) var options: NewDeviceOptions?
    @Published private(set) var busy = false
    @Published private(set) var loaded = false
    /// The last error, in words; cleared by the next action.
    @Published var message: String?

    private let manager: DeviceManager

    init(manager: DeviceManager = DeviceManager(store: .userDefault(), backend: SimulatorBridge.makeBackend())) {
        self.manager = manager
    }

    /// Reads the devices and what Xcode can make from. Without Xcode the list still shows; only the sheet is empty.
    func refresh() async {
        do {
            rows = try await manager.rows()
        } catch {
            message = String(describing: error)
        }
        options = try? await manager.newDeviceOptions()
        loaded = true
    }

    /// Runs one action, then reloads the list. Returns whether it worked.
    @discardableResult
    private func perform(_ work: () async throws -> Void) async -> Bool {
        message = nil
        busy = true
        defer { busy = false }
        var worked = true
        do {
            try await work()
        } catch {
            message = String(describing: error)
            worked = false
        }
        await refresh()
        return worked
    }

    @discardableResult
    func create(model: DeviceModel, runtime: Runtime, name: String) async -> Bool {
        await perform { try await manager.create(model: model, runtime: runtime, name: name) }
    }

    @discardableResult
    func rename(_ row: DeviceRow, to name: String) async -> Bool {
        await perform { try await manager.rename(row.id, to: name) }
    }

    func duplicate(_ row: DeviceRow) async {
        await perform { try await manager.duplicate(row.id) }
    }

    func erase(_ row: DeviceRow) async {
        await perform { try await manager.reset(row.id) }
    }

    func delete(_ row: DeviceRow) async {
        await perform { try await manager.delete(row.id) }
    }

    /// "Get more runtimes": Xcode has no public link to its Components (Platforms) pane, so this opens Xcode and the
    /// sheet says which pane to open.
    func openXcode() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: RuntimeHelp.xcodeBundleIdentifier) else {
            message = "Xcode is not installed. Install it from the App Store, then open Settings > Components."
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
