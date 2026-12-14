import Foundation

/// What `devicelab-emu/1` adds to a device DeviceLab asked for: the id DeviceLab chose (never the emulator's own),
/// and the resources it asked for. A simulator does not enforce cpus, memory or disk (`Display` is the one real
/// resource), so these are kept only to echo them in the record's `spec`. Devices made in the emulator's own window
/// have none, and headless mode does not list them.
public struct ControlInfo: Codable, Equatable, Sendable {
    public var deviceID: String
    public var imageID: String
    public var modelID: String
    public var cpus: Int
    public var memoryMB: Int
    public var diskGB: Int
    /// The label the person gave the device; informational.
    public var label: String?

    public init(deviceID: String, imageID: String, modelID: String, cpus: Int, memoryMB: Int, diskGB: Int, label: String? = nil) {
        self.deviceID = deviceID
        self.imageID = imageID
        self.modelID = modelID
        self.cpus = cpus
        self.memoryMB = memoryMB
        self.diskGB = diskGB
        self.label = label
    }
}

/// A device the emulator keeps: its spec, its state and the simulator behind it.
public struct DeviceRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var spec: DeviceSpec
    public var state: DeviceState
    /// The simulator's UDID in the emulator's private device set, once it exists.
    public var simulatorUDID: String?
    public var createdAt: Date
    /// Why the device is in `error`, if it is.
    public var lastError: String?
    /// Set for a device `devicelab-emu/1` made; nil for one made in the window.
    public var control: ControlInfo?

    public init(
        id: UUID = UUID(), name: String, spec: DeviceSpec, state: DeviceState = .creating,
        simulatorUDID: String? = nil, createdAt: Date = Date(), lastError: String? = nil,
        control: ControlInfo? = nil
    ) {
        self.id = id
        self.name = name
        self.spec = spec
        self.state = state
        self.simulatorUDID = simulatorUDID
        self.createdAt = createdAt
        self.lastError = lastError
        self.control = control
    }
}
