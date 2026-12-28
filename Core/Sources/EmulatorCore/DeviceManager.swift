import Foundation

public enum DeviceManagerError: Error, Equatable, CustomStringConvertible {
    case unknownDevice(UUID)
    case transition(TransitionError)

    public var description: String {
        switch self {
        case .unknownDevice(let id): return "no device \(id.uuidString.lowercased())"
        case .transition(let error): return error.description
        }
    }
}

/// A change a client may want to hear about: the lifecycle moved a device, or a long operation made progress.
public enum ManagerEvent: Sendable {
    /// `record.state` is the new state; `previous` is nil for a device that was just made (`creating`).
    case state(record: DeviceRecord, previous: DeviceState?, reason: String?)
    case progress(record: DeviceRecord, stage: String, fraction: Double?, message: String?)
}

/// Where a long operation (`beginStart`, ...) goes on after its first step. A stop, reset or delete that comes in
/// meanwhile makes the operation stale: it then ends quietly and leaves the device to the newer one.
public struct Operation: Sendable, Equatable {
    public let id: UUID
    fileprivate let epoch: Int
    /// For a reset: the device was booted when the reset began.
    public let wasAlive: Bool
}

/// The core both clients use: the window and headless mode create, start, stop, reset and delete devices only
/// through this type. It applies the lifecycle, keeps the records and calls the backend.
///
/// Each long operation comes in two halves so a client can answer first and follow with events (`devicelab-emu/1`):
/// `beginX` takes the first lifecycle step and returns at once, `continueX` does the work and takes the last step.
/// `start`, `stop`, `reset` and `create` are both halves in a row.
public actor DeviceManager {
    public let store: DeviceStore
    private let backend: any SimulatorBackend
    private let readinessPolicy: ReadinessPolicy
    private var observer: (@Sendable (ManagerEvent) -> Void)?
    private var epochs: [UUID: Int] = [:]
    /// Damaged simulator identities stay visible in list but cannot be acted on.
    private var ambiguousControlIDs: Set<UUID> = []

    /// Calls `observer` for every state change, inside the manager: it must return quickly and never call back in.
    public func setObserver(_ observer: (@Sendable (ManagerEvent) -> Void)?) {
        self.observer = observer
    }

    /// A new operation on the device makes every earlier one stale.
    private func supersede(_ id: UUID) -> Int {
        let next = (epochs[id] ?? 0) + 1
        epochs[id] = next
        return next
    }

    private func isCurrent(_ op: Operation) -> Bool { epochs[op.id] == op.epoch }

    public init(store: DeviceStore, backend: any SimulatorBackend, readiness: ReadinessPolicy = .default) {
        self.store = store
        self.backend = backend
        self.readinessPolicy = readiness
    }

    public func catalog() async throws -> BackendCatalog {
        try await backend.catalog()
    }

    public func devices() throws -> [DeviceRecord] {
        try store.list()
    }

    public func device(_ id: UUID) throws -> DeviceRecord {
        guard let record = try store.load(id: id) else { throw DeviceManagerError.unknownDevice(id) }
        return record
    }

    /// Devices `devicelab-emu/1` made, oldest first. Devices made in the window are not DeviceLab's.
    public func controlDevices() throws -> [DeviceRecord] {
        try store.list().filter { $0.control != nil }
    }

    /// Called once, under the headless directory lock and before accepting
    /// connections. A new process cannot adopt the previous process's runner.
    func recoverHeadlessDevices() async throws {
        let records = try store.list()
        let owners = Dictionary(grouping: records.compactMap { $0.simulatorUDID?.lowercased() }, by: { $0 })
        for var record in records where record.control != nil {
            // A damaged record must not target a different device (including
            // simctl's "booted" alias) or a desktop-owned simulator.
            guard let udid = record.simulatorUDID else {
                // Creation never returned a simulator id. Deleting this
                // metadata-only record is safe and lets the host retry.
                record.state = .error
                record.lastError = "Device creation did not finish. Delete this record and try again."
                try store.save(record)
                continue
            }
            guard UUID(uuidString: udid) != nil, owners[udid.lowercased()]?.count == 1 else {
                ambiguousControlIDs.insert(record.id)
                record.state = .error
                record.lastError = "Invalid or shared simulator identity. Check the device record."
                try store.save(record)
                continue
            }
            switch record.state {
            case .stopped:
                continue
            case .creating, .deleting:
                // An interrupted operation has no continuation in this process.
                // Preserve its files and require an explicit retry.
                record.lastError = "The emulator exited while \(record.state.rawValue) this device."
                record.state = .error
                try store.save(record)
            case .running, .starting, .stopping, .resetting, .quarantined, .error:
                // A failed boot can leave SpringBoard running even in .error.
                do {
                    try await backend.shutdown(udid: udid)
                } catch {
                    record.state = .error
                    record.lastError = "Could not stop the previous simulator session."
                    try store.save(record)
                    continue
                }
                if record.state != .error { try apply(.observedStopped, to: &record) }
            }
        }
    }

    /// The device DeviceLab knows by `deviceID`, if there is one.
    public func device(deviceID: String) throws -> DeviceRecord? {
        let found = try controlDevices().first { $0.control?.deviceID == deviceID }
        if let found, ambiguousControlIDs.contains(found.id) {
            throw BackendError.failed("Invalid or shared simulator identity. Check the device record.")
        }
        return found
    }

    /// Creates a record in `creating`, makes the simulator and leaves the device `stopped`, or `error` if the
    /// backend failed.
    @discardableResult
    public func create(
        name: String, spec: DeviceSpec, control: ControlInfo? = nil, guestToken: String? = nil
    ) async throws -> DeviceRecord {
        let begun = try beginCreate(name: name, spec: spec, control: control, guestToken: guestToken)
        return try await continueCreate(begun.id)
    }

    /// The first half of `create`: the record in `creating`, with its guest token kept apart.
    public func beginCreate(
        name: String, spec: DeviceSpec, control: ControlInfo? = nil, guestToken: String? = nil
    ) throws -> DeviceRecord {
        try spec.validate()
        let record = DeviceRecord(name: name, spec: spec, control: control)
        try store.save(record)
        if let guestToken { try store.saveGuestToken(guestToken, id: record.id) }
        observer?(.state(record: record, previous: nil, reason: nil))
        return record
    }

    /// The second half: the simulator is made and the device is `stopped`, or `error`.
    @discardableResult
    public func continueCreate(_ id: UUID) async throws -> DeviceRecord {
        var record = try device(id)
        guard record.state == .creating else { return record }
        observer?(.progress(record: record, stage: "create", fraction: nil, message: "Creating the simulator."))
        do {
            record.simulatorUDID = try await backend.create(name: record.name, spec: record.spec)
            return try apply(.created, to: &record)
        } catch let error as BackendError {
            return try failed(&record, error)
        }
    }

    /// Open a local device in the desktop window. A record saved as running may have
    /// survived a reboot. Check SpringBoard and the runner before reusing its session.
    public func openInWindow(_ id: UUID) async throws -> DeviceRecord {
        var record = try device(id)
        guard record.control == nil else {
            throw DeviceManagementError.notAllowed("Open this device in DeviceLab.")
        }
        guard let udid = record.simulatorUDID else {
            throw DeviceManagementError.notAllowed(record.lastError ?? "Device creation did not finish. Create a new device.")
        }
        if record.state == .running {
            let epoch = epochs[id]
            let readiness = try await backend.readiness(udid: udid)
            record = try device(id)
            // Never undo a stop, reset or newer start while checking readiness.
            guard epochs[id] == epoch, record.state == .running else { return record }
            if readiness.isReady { return record }
            if readiness.isUsable {
                try quarantine(&record, readiness, event: .quarantine)
            } else {
                try apply(.observedStopped, to: &record)
            }
        }
        guard DeviceLifecycle.canApply(.start, to: record.state) else {
            throw DeviceManagementError.notAllowed("This device is \(record.state.rawValue). Wait for it to finish.")
        }
        return try await start(id)
    }

    @discardableResult
    public func start(_ id: UUID) async throws -> DeviceRecord {
        let op = try beginStart(id)
        return try await continueStart(op)
    }

    public func beginStart(_ id: UUID) throws -> Operation {
        var record = try device(id)
        try apply(.start, to: &record)
        return Operation(id: id, epoch: supersede(id), wasAlive: false)
    }

    /// Boots the simulator and waits until the device is ready. Returns the device as it is then; when a stop, a reset
    /// or a delete overtook the start, it changes nothing and returns the device as that left it.
    @discardableResult
    public func continueStart(_ op: Operation) async throws -> DeviceRecord {
        var record = try device(op.id)
        guard isCurrent(op), record.state == .starting else { return record }
        do {
            let udid = try udid(record)
            try await backend.boot(udid: udid, guestToken: store.guestToken(id: op.id))
            guard isCurrent(op) else { return try await overtaken(op, udid: udid) }
            let readiness = try await waitUntilReady(udid, op: op)
            guard isCurrent(op) else { return try await overtaken(op, udid: udid) }
            try apply(.started, to: &record)
            if !readiness.isReady { try quarantine(&record, readiness, event: .quarantine) }
            return record
        } catch let error as BackendError {
            guard isCurrent(op) else { return try device(op.id) }
            return try failed(&record, error)
        }
    }

    /// The simulator may have booted after the stop that overtook the start asked it to shut down: ask again.
    private func overtaken(_ op: Operation, udid: String) async throws -> DeviceRecord {
        if let record = try? device(op.id), record.state == .stopping || record.state == .stopped {
            try? await backend.shutdown(udid: udid)
        }
        return try device(op.id)
    }

    /// Recheck ownership after a desktop row was selected. The headless API
    /// uses stop(_:) on devices it owns and does not call this entry point.
    public func stopInWindow(_ id: UUID) async throws -> DeviceRecord {
        guard try device(id).control == nil else {
            throw DeviceManagementError.notAllowed("Stop this device in DeviceLab.")
        }
        return try await stop(id)
    }

    @discardableResult
    public func stop(_ id: UUID) async throws -> DeviceRecord {
        let op = try beginStop(id)
        return try await continueStop(op)
    }

    public func beginStop(_ id: UUID) throws -> Operation {
        var record = try device(id)
        try apply(.stop, to: &record)
        return Operation(id: id, epoch: supersede(id), wasAlive: false)
    }

    @discardableResult
    public func continueStop(_ op: Operation) async throws -> DeviceRecord {
        var record = try device(op.id)
        guard isCurrent(op), record.state == .stopping else { return record }
        do {
            try await backend.shutdown(udid: try udid(record))
            guard isCurrent(op), record.state == .stopping else { return try device(op.id) }
            return try apply(.stopped, to: &record)
        } catch let error as BackendError {
            guard isCurrent(op) else { return try device(op.id) }
            return try failed(&record, error)
        }
    }

    /// Erases the simulator. A device that was booted is booted again; otherwise it stays stopped.
    @discardableResult
    public func reset(_ id: UUID) async throws -> DeviceRecord {
        let op = try beginReset(id)
        return try await continueReset(op)
    }

    public func beginReset(_ id: UUID) throws -> Operation {
        var record = try device(id)
        let wasAlive = record.state.isAlive
        try apply(.reset, to: &record)
        return Operation(id: id, epoch: supersede(id), wasAlive: wasAlive)
    }

    @discardableResult
    public func continueReset(_ op: Operation) async throws -> DeviceRecord {
        var record = try device(op.id)
        guard isCurrent(op), record.state == .resetting else { return record }
        do {
            let udid = try udid(record)
            if op.wasAlive { try await backend.shutdown(udid: udid) }
            guard isCurrent(op) else { return try device(op.id) }
            try await backend.erase(udid: udid)
            guard isCurrent(op) else { return try device(op.id) }
            if op.wasAlive {
                try await backend.boot(udid: udid, guestToken: store.guestToken(id: op.id))
                guard isCurrent(op) else { return try await overtaken(op, udid: udid) }
                let readiness = try await waitUntilReady(udid, op: op)
                guard isCurrent(op) else { return try await overtaken(op, udid: udid) }
                if !readiness.isReady { try quarantine(&record, readiness, event: .resetFailed) }
                else { try apply(.resetRunning, to: &record) }
                return record
            }
            return try apply(.resetStopped, to: &record)
        } catch let error as BackendError {
            guard isCurrent(op) else { return try device(op.id) }
            return try failed(&record, error)
        }
    }

    /// Renames the device and its simulator. Works in any state a person can see the device in.
    @discardableResult
    public func rename(_ id: UUID, to name: String) async throws -> DeviceRecord {
        var record = try device(id)
        guard DeviceAction.available(in: record.state).contains(.rename) else {
            throw DeviceManagementError.notAllowed("A device that is \(record.state.rawValue) cannot be renamed.")
        }
        let name = try DeviceNaming.validate(name)
        if let udid = record.simulatorUDID { try await backend.rename(udid: udid, name: name) }
        record.name = name
        try store.save(record)
        return record
    }

    /// Copies a stopped device: a new simulator with the same apps and data, the same spec, in `stopped`. The copy
    /// is the person's own (it has no `devicelab-emu/1` identity) and gets its own guest token when it is started.
    @discardableResult
    public func duplicate(_ id: UUID, name: String? = nil) async throws -> DeviceRecord {
        let source = try device(id)
        guard source.state == .stopped else {
            throw DeviceManagementError.notAllowed(
                "Stop the device first: only a stopped device can be duplicated (it is \(source.state.rawValue)).")
        }
        let copyName = try name.map(DeviceNaming.validate)
            ?? DeviceNaming.copyName(of: source.name, existing: try store.list().map(\.name))
        let copyUDID = try await backend.clone(udid: try udid(source), name: copyName)
        var record = DeviceRecord(name: copyName, spec: source.spec, simulatorUDID: copyUDID)
        try store.save(record)
        observer?(.state(record: record, previous: nil, reason: nil))
        return try apply(.created, to: &record)
    }

    /// Deletes the simulator and the record.
    public func delete(_ id: UUID) async throws {
        var record = try device(id)
        let beforeDeletion = record
        let needsShutdown = record.state.isAlive
        try apply(.delete, to: &record)
        _ = supersede(id)
        do {
            if let udid = record.simulatorUDID {
                do {
                    if needsShutdown { try? await backend.shutdown(udid: udid) }
                    try await backend.delete(udid: udid)
                } catch BackendError.unknownSimulator {
                    // Already gone: deleting the record is all that is left.
                }
            }
            try store.remove(id: id)
        } catch {
            // The pending deletion has no continuation now. Restore a record
            // that permits retry instead of reporting "stopping" forever.
            record = beforeDeletion
            _ = try failed(&record, .failed("Could not finish deleting this device. Retry deletion."))
            throw error
        }
    }

    // MARK: Screen, input and apps (a device must be running, or quarantined with SpringBoard up)

    public func frame(_ id: UUID, request: FrameRequest = FrameRequest()) async throws -> Frame {
        try await backend.frame(udid: try usableUDID(id), request: request)
    }

    public func touch(_ id: UUID, phase: TouchPhase, x: Double, y: Double) async throws {
        try await backend.touch(udid: try usableUDID(id), phase: phase, x: x, y: y)
    }

    public func key(_ id: UUID, usage: UInt32, down: Bool) async throws {
        try await backend.key(udid: try usableUDID(id), usage: usage, down: down)
    }

    public func button(_ id: UUID, _ button: HardwareButton, down: Bool) async throws {
        try await backend.button(udid: try usableUDID(id), button: button, down: down)
    }

    public func pasteboard(_ id: UUID, text: String) async throws {
        let udid = try usableUDID(id)
        try Clipboard.checkSize(text.utf8.count)
        try await backend.pasteboard(udid: udid, text: text)
    }

    // MARK: Extended controls (IOS-E5): the window's panels and `devicelab-emu/1` both go through these.

    public func pasteboardText(_ id: UUID) async throws -> String? {
        let udid = try usableUDID(id)
        let epoch = epochs[id]
        let text = try await backend.pasteboardText(udid: udid)
        // An erase or restart can finish with the same UDID while pbpaste is running.
        guard !Task.isCancelled, epochs[id] == epoch, try usableUDID(id) == udid else {
            throw BackendError.failed("The simulator changed during the read.")
        }
        if let text { try Clipboard.checkSize(text.utf8.count) }
        return text
    }

    public func setLocation(_ id: UUID, _ point: Coordinate) async throws {
        guard point.isValid else { throw BackendError.failed("not a latitude and longitude") }
        try await backend.setLocation(udid: try usableUDID(id), point)
    }

    public func playRoute(_ id: UUID, _ route: Route) async throws {
        try route.validate()
        try await backend.playRoute(udid: try usableUDID(id), route.downsampled())
    }

    public func clearLocation(_ id: UUID) async throws {
        try await backend.clearLocation(udid: try usableUDID(id))
    }

    public func setAppearance(_ id: UUID, _ appearance: Appearance) async throws {
        try await backend.setAppearance(udid: try usableUDID(id), appearance)
    }

    public func setIncreasedContrast(_ id: UUID, _ enabled: Bool) async throws {
        try await backend.setIncreasedContrast(udid: try usableUDID(id), enabled)
    }

    public func overrideStatusBar(_ id: UUID, _ override: StatusBarOverride) async throws {
        try override.validate()
        try await backend.overrideStatusBar(udid: try usableUDID(id), override)
    }

    public func clearStatusBar(_ id: UUID) async throws {
        try await backend.clearStatusBar(udid: try usableUDID(id))
    }

    /// The battery as the status bar shows it (`simctl status_bar`): the simulator has no battery, so apps that read
    /// `UIDevice.batteryLevel` do not see it.
    public func setBattery(_ id: UUID, level: Int, state: BatteryState) async throws {
        try await overrideStatusBar(id, StatusBarOverride(batteryState: state, batteryLevel: level))
    }

    public func pushNotification(_ id: UUID, bundleID: String, payload: Data) async throws {
        try BundleIdentifier.validate(bundleID)
        try await backend.pushNotification(udid: try usableUDID(id), bundleID: bundleID, payload: try PushPayload.validate(payload))
    }

    public func setPermission(_ id: UUID, bundleID: String, service: PrivacyService, action: PrivacyAction) async throws {
        try BundleIdentifier.validate(bundleID)
        try await backend.setPermission(udid: try usableUDID(id), bundleID: bundleID, service: service, action: action)
    }

    /// Face ID or Touch ID, whichever the device's model has (`BiometricKind.forModel`).
    public func biometric(_ id: UUID, _ action: BiometricAction) async throws {
        let record = try device(id)
        try await backend.biometric(
            udid: try usableUDID(id), kind: BiometricKind.forModel(record.spec.model.identifier), action: action)
    }

    /// Which sensor a device's model has.
    public func biometricKind(_ id: UUID) throws -> BiometricKind {
        BiometricKind.forModel(try device(id).spec.model.identifier)
    }

    public func openURL(_ id: UUID, _ url: String) async throws {
        try OpenURL.validate(url)
        try await backend.openURL(udid: try usableUDID(id), url: url)
    }

    public func shake(_ id: UUID) async throws {
        try await backend.shake(udid: try usableUDID(id))
    }

    public func setOrientation(_ id: UUID, _ orientation: PhoneOrientation) async throws {
        try await backend.setOrientation(udid: try usableUDID(id), orientation)
    }

    public func multiTouch(_ id: UUID, phase: TouchPhase, points: [PhonePoint]) async throws {
        try await backend.multiTouch(udid: try usableUDID(id), phase: phase, points: points)
    }

    /// One desktop action for a simulator build selected in the Mac file picker.
    /// Read metadata only. simctl performs the actual install and checks the binary.
    public func installAndLaunchInWindow(_ app: URL, on id: UUID) async throws -> String {
        let target = try device(id)
        guard target.control == nil, target.state == .running else {
            throw DeviceManagementError.notAllowed("Start a local simulator before installing an app.")
        }
        let udid = try usableUDID(id)
        let epoch = epochs[id]
        guard app.isFileURL, app.pathExtension == "app",
              let data = try? Data(contentsOf: app.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              plist["CFBundlePackageType"] as? String == "APPL",
              let bundleID = plist["CFBundleIdentifier"] as? String else {
            throw BackendError.failed("Choose a built iOS Simulator .app with a valid Info.plist.")
        }
        try BundleIdentifier.validate(bundleID)
        let platforms = plist["CFBundleSupportedPlatforms"] as? [String] ?? []
        let platform = (plist["DTPlatformName"] as? String)?.lowercased()
        guard platforms.contains("iPhoneSimulator") || (platforms.isEmpty && platform == "iphonesimulator"),
              platform == nil || platform == "iphonesimulator" else {
            throw BackendError.failed("Build the app for an iOS Simulator destination in Xcode, then choose that .app.")
        }
        try await backend.install(app: app, udid: udid)
        // A stop, reset or replacement may have happened while simctl was installing.
        guard !Task.isCancelled, epochs[id] == epoch,
              let current = try? device(id), current.control == nil,
              current.simulatorUDID == udid, current.state == .running else {
            throw BackendError.failed("The device changed during installation. Launch was canceled.")
        }
        do {
            try await backend.launch(bundleID: bundleID, udid: udid)
        } catch {
            throw BackendError.failed("Installed \(bundleID), but launch failed. \(error)")
        }
        return bundleID
    }

    public func install(app: URL, on id: UUID) async throws {
        try await backend.install(app: app, udid: try usableUDID(id))
    }

    public func launch(bundleID: String, on id: UUID) async throws {
        try await backend.launch(bundleID: bundleID, udid: try usableUDID(id))
    }

    public func terminate(bundleID: String, on id: UUID) async throws {
        try await backend.terminate(bundleID: bundleID, udid: try usableUDID(id))
    }

    public func runnerEndpoint(_ id: UUID) async throws -> RunnerEndpoint? {
        await backend.runnerEndpoint(udid: try usableUDID(id))
    }

    private func usableUDID(_ id: UUID) throws -> String {
        let record = try device(id)
        guard record.state == .running || record.state == .quarantined else {
            throw BackendError.failed("the device is \(record.state.rawValue), not running")
        }
        return try udid(record)
    }

    /// Polls until the device is ready, its runner exits or `readinessPolicy.timeout` passes. Returns the last reading; throws when
    /// SpringBoard never came up (the screen and input would not work).
    private func waitUntilReady(_ udid: String, op: Operation) async throws -> Readiness {
        let deadline = Date().addingTimeInterval(readinessPolicy.timeout)
        var last = try await backend.readiness(udid: udid)
        while !last.isReady && !last.runnerExited && Date() < deadline && isCurrent(op) {
            try await Task.sleep(nanoseconds: UInt64(max(readinessPolicy.pollInterval, 0.001) * 1_000_000_000))
            last = try await backend.readiness(udid: udid)
        }
        if !isCurrent(op) { return last }
        if !last.isUsable {
            throw BackendError.failed("timed out waiting for SpringBoard: \(last.detail ?? last.summary)")
        }
        return last
    }

    /// The device is up but failed its health check: the UI runner required for it does not answer.
    private func quarantine(_ record: inout DeviceRecord, _ readiness: Readiness, event: DeviceEvent) throws {
        try apply(event, to: &record)
        record.lastError = "the UI runner did not answer: \(readiness.detail ?? readiness.summary)"
        try store.save(record)
    }

    private func udid(_ record: DeviceRecord) throws -> String {
        guard let udid = record.simulatorUDID else { throw BackendError.unknownSimulator("(none)") }
        return udid
    }

    @discardableResult
    private func apply(_ event: DeviceEvent, to record: inout DeviceRecord) throws -> DeviceRecord {
        let previous = record.state
        do {
            record.state = try DeviceLifecycle.next(from: record.state, on: event)
        } catch let error as TransitionError {
            throw DeviceManagerError.transition(error)
        }
        if record.state != .error { record.lastError = nil }
        try store.save(record)
        observer?(.state(record: record, previous: previous, reason: nil))
        return record
    }

    private func failed(_ record: inout DeviceRecord, _ error: BackendError) throws -> DeviceRecord {
        let previous = record.state
        record.state = try DeviceLifecycle.next(from: record.state, on: .fail)
        record.lastError = error.description
        try store.save(record)
        observer?(.state(record: record, previous: previous, reason: error.description))
        return record
    }
}
