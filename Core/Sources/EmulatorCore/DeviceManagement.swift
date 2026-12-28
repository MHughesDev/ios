import Foundation

/// What went wrong in the device manager's own checks (a bad name, an action the device's state does not allow). The
/// lifecycle's refusals stay `DeviceManagerError`, which `devicelab-emu/1` maps; these never reach that protocol.
public enum DeviceManagementError: Error, Equatable, CustomStringConvertible {
    case invalidName(String)
    case notAllowed(String)
    case noRuntime(String)
    case noModel(String)

    public var description: String {
        switch self {
        case .invalidName(let why), .notAllowed(let why), .noRuntime(let why), .noModel(let why): return why
        }
    }
}

/// Device names: what is accepted, and the default names for new devices and copies.
public enum DeviceNaming {
    public static let maxLength = 64

    /// The trimmed name, or why it cannot be used.
    public static func validate(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw DeviceManagementError.invalidName("A device needs a name.") }
        if trimmed.count > maxLength {
            throw DeviceManagementError.invalidName("A device name can have at most \(maxLength) characters.")
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            throw DeviceManagementError.invalidName("A device name cannot contain control characters.")
        }
        return trimmed
    }

    /// `base`, or `base 2`, `base 3`, ... when `existing` already has it (compared without case).
    public static func unique(_ base: String, among existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    /// "Phone copy", then "Phone copy 2", ... for a duplicate of "Phone".
    public static func copyName(of name: String, existing: [String]) -> String {
        unique(String((name + " copy").prefix(maxLength)), among: existing)
    }
}

/// What a person can do to a device in the manager.
public enum DeviceAction: String, CaseIterable, Sendable {
    case rename, duplicate, erase, delete

    /// The actions a device in `state` allows. A simulator can only be cloned while it is shut down, and a device
    /// that is changing state (`creating`, `starting`, `stopping`, `resetting`, `deleting`) is left alone.
    public static func available(in state: DeviceState) -> Set<DeviceAction> {
        var actions: Set<DeviceAction> = []
        switch state {
        case .stopped, .running, .quarantined, .error: actions.insert(.rename)
        default: break
        }
        if state == .stopped { actions.insert(.duplicate) }
        if DeviceLifecycle.canApply(.reset, to: state) { actions.insert(.erase) }
        if DeviceLifecycle.canApply(.delete, to: state) { actions.insert(.delete) }
        return actions
    }
}

/// One row of the device list.
public struct DeviceRow: Equatable, Identifiable, Sendable {
    public var record: DeviceRecord
    /// The runtime the device was made with is no longer installed (Xcode removed it): it will not boot.
    public var runtimeMissing: Bool

    public var id: UUID { record.id }
    public var actions: Set<DeviceAction> { DeviceAction.available(in: record.state) }

    /// The desktop window only controls local devices that have finished creation.
    public var openTitle: String? {
        guard record.control == nil, record.simulatorUDID != nil else { return nil }
        if record.state == .running { return "Open" }
        guard !runtimeMissing, DeviceLifecycle.canApply(.start, to: record.state) else { return nil }
        return record.state == .stopped ? "Start" : "Retry"
    }

    public var canStopInWindow: Bool {
        guard record.control == nil, record.simulatorUDID != nil else { return false }
        return DeviceLifecycle.canApply(.stop, to: record.state)
    }

    /// "iPhone 16 · iOS 18.4".
    public var subtitle: String { "\(record.spec.model.name) · \(record.spec.runtime.displayName)" }

    public var statusText: String {
        var text = record.state.rawValue.prefix(1).uppercased() + String(record.state.rawValue.dropFirst())
        if runtimeMissing { text += " (runtime not installed)" }
        return text
    }

    public init(record: DeviceRecord, runtimeMissing: Bool) {
        self.record = record
        self.runtimeMissing = runtimeMissing
    }
}

/// What the "New device" sheet offers, and how its choice becomes a spec.
public struct NewDeviceOptions: Equatable, Sendable {
    public var models: [DeviceModel]
    public var runtimes: [Runtime]

    public init(catalog: BackendCatalog) {
        self.models = catalog.models.sorted { ($0.family == .phone ? 0 : 1, $0.name) < ($1.family == .phone ? 0 : 1, $1.name) }
        self.runtimes = catalog.runtimes
    }

    /// No iOS runtime is installed: the sheet cannot create anything and points at `RuntimeHelp`.
    public var needsRuntime: Bool { runtimes.isEmpty }

    /// The default pick: an iPhone 16 (else the first phone) and the newest runtime.
    public var defaultModel: DeviceModel? {
        models.first { $0.name == "iPhone 16" } ?? models.first { $0.family == .phone } ?? models.first
    }
    public var defaultRuntime: Runtime? { runtimes.first }

    /// The spec for a choice. The screen comes from the model (`DisplayCatalog`).
    public func spec(model: DeviceModel, runtime: Runtime) throws -> DeviceSpec {
        guard models.contains(model) else { throw DeviceManagementError.noModel("\(model.name) is not available in this Xcode.") }
        guard runtimes.contains(runtime) else {
            throw DeviceManagementError.noRuntime("\(runtime.displayName) is not installed. \(RuntimeHelp.summary)")
        }
        return DeviceSpec(model: model, runtime: runtime, display: DisplayCatalog.display(for: model))
    }

    /// The name a new device gets unless the person types one: "iPhone 16", then "iPhone 16 2", ...
    public func defaultName(for model: DeviceModel, existing: [String]) -> String {
        DeviceNaming.unique(model.name, among: existing)
    }
}

/// "Get more runtimes": the app opens Xcode (there is no public way to open its settings pane directly) and shows
/// these steps in plain words.
public enum RuntimeHelp {
    public static let xcodeBundleIdentifier = "com.apple.dt.Xcode"

    public static let title = "Get more iOS runtimes"

    public static let steps: [String] = [
        "Xcode opens. Choose Xcode > Settings in its menu bar (or press Command-comma).",
        "Open the Components tab. In recent Xcode versions it is called Platforms.",
        "Next to iOS, click Get (or the + button, then iOS), and pick the version you want.",
        "Wait for the download to finish, then come back and press Refresh.",
    ]

    public static let summary = "Add one in Xcode: Settings > Components (called Platforms in recent versions), then Get next to iOS."

    /// The same download from a terminal, for people who prefer it.
    public static let command = "xcodebuild -downloadPlatform iOS"

    public static var explanation: String { steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") }
}

extension DeviceManager {
    /// The device list with each device's runtime checked against what is installed now. When the catalog cannot be
    /// read (no Xcode), nothing is flagged.
    public func rows() async throws -> [DeviceRow] {
        let records = try devices()
        let installed = try? await catalog().runtimes.map(\.identifier)
        return records.map { record in
            DeviceRow(
                record: record,
                runtimeMissing: installed.map { !$0.contains(record.spec.runtime.identifier) } ?? false)
        }
    }

    /// What the New device sheet offers.
    public func newDeviceOptions() async throws -> NewDeviceOptions {
        NewDeviceOptions(catalog: try await catalog())
    }

    /// Creates a device from the sheet's choice; an empty name becomes the model's name, made unique.
    @discardableResult
    public func create(model: DeviceModel, runtime: Runtime, name: String?) async throws -> DeviceRecord {
        let options = try await newDeviceOptions()
        let spec = try options.spec(model: model, runtime: runtime)
        let existing = try devices().map(\.name)
        let given = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chosen = try given.isEmpty ? options.defaultName(for: model, existing: existing) : DeviceNaming.validate(given)
        let record = try await create(name: chosen, spec: spec)
        // Headless clients need a failed creation as a state event. The desktop
        // should show the failure and let Retry create a real simulator.
        if record.state == .error {
            if record.simulatorUDID == nil { try await delete(record.id) }
            throw BackendError.failed(record.lastError ?? "Could not create \(chosen).")
        }
        return record
    }
}
