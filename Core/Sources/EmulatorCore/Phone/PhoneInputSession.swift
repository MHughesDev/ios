import Foundation

/// Tracks one view's forwarded input. A release belongs to the device that
/// received the press, including when another window takes focus mid-gesture.
public struct PhoneInputSession: Sendable {
    public enum Event: Equatable, Sendable {
        case key(UInt32, Bool)
        case touch(TouchPhase, PhonePoint)
    }

    public private(set) var deviceID: UUID?
    private var keys = Set<UInt32>()
    private var finger: PhonePoint?

    public init() {}

    public var isTouching: Bool { finger != nil }

    /// Return true only for an event that should reach this simulator.
    /// The caller must release any held inputs before switching devices.
    public mutating func accept(_ event: Event, on id: UUID) -> Bool {
        guard deviceID == nil || deviceID == id else { return false }
        switch event {
        case let .key(usage, down):
            if down {
                guard keys.insert(usage).inserted else { return false }
            } else {
                guard keys.remove(usage) != nil else { return false }
            }
        case let .touch(.down, point):
            guard finger == nil else { return false }
            finger = point
        case let .touch(.move, point):
            guard finger != nil else { return false }
            finger = point
        case .touch(.up, _):
            guard finger != nil else { return false }
            finger = nil
        }
        deviceID = keys.isEmpty && finger == nil ? nil : id
        return true
    }

    /// Lift at the last position sent to the guest. Release ordinary keys
    /// before their modifiers. Repeated focus-loss notifications are harmless.
    public mutating func release() -> (deviceID: UUID, events: [Event])? {
        guard let id = deviceID else { return nil }
        var events = [Event]()
        if let finger { events.append(.touch(.up, finger)) }
        events += keys.sorted().map { .key($0, false) }
        self = PhoneInputSession()
        return (id, events)
    }
}
