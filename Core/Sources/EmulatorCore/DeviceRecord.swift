import Foundation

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

    public init(
        id: UUID = UUID(), name: String, spec: DeviceSpec, state: DeviceState = .creating,
        simulatorUDID: String? = nil, createdAt: Date = Date(), lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.spec = spec
        self.state = state
        self.simulatorUDID = simulatorUDID
        self.createdAt = createdAt
        self.lastError = lastError
    }
}
