/// A device's lifecycle, in DeviceLab's words (DeviceLab `apps/api/app/lab/fsm.py`, ADR-0010), so a state reads the
/// same in the emulator, in `devicelab-emu/1` and in DeviceLab.
///
///     creating -> stopped <-> starting -> running -> stopping -> stopped
///     running/stopped -> resetting -> running/stopped
///     running -> quarantined ; resetting -> quarantined (a failed reset)
///     quarantined -> starting | resetting | stopping
///     any -> error ; any -> deleting
public enum DeviceState: String, Codable, Sendable, CaseIterable {
    case creating
    case stopped
    case starting
    case running
    case stopping
    case resetting
    case quarantined
    case error
    case deleting

    /// States in which the simulator may be booted.
    public var isAlive: Bool {
        switch self {
        case .starting, .running, .stopping, .resetting, .quarantined: return true
        default: return false
        }
    }
}

/// What happens to a device. The names match DeviceLab's FSM triggers.
public enum DeviceEvent: String, Codable, Sendable, CaseIterable {
    case created
    case start
    case started
    case stop
    case stopped
    case reset
    case resetRunning = "reset_running"
    case resetStopped = "reset_stopped"
    case quarantine
    case resetFailed = "reset_failed"
    case fail
    case delete
    case observedRunning = "observed_running"
    case observedStopped = "observed_stopped"
}

public struct TransitionError: Error, Equatable, CustomStringConvertible {
    public let state: DeviceState
    public let event: DeviceEvent

    public init(state: DeviceState, event: DeviceEvent) {
        self.state = state
        self.event = event
    }

    public var description: String { "cannot \(event.rawValue) a device that is \(state.rawValue)" }
}

/// The transition table. Pure, so the window, the headless mode and the tests share it.
public enum DeviceLifecycle {
    private static let all = DeviceState.allCases
    private static let notDeleting = all.filter { $0 != .deleting }

    /// For each event, the states it may come from and the state it leads to.
    public static let table: [DeviceEvent: (from: Set<DeviceState>, to: DeviceState)] = [
        .created: ([.creating], .stopped),
        .start: ([.stopped, .error, .quarantined], .starting),
        .started: ([.starting], .running),
        .stop: ([.running, .starting, .resetting, .error, .quarantined], .stopping),
        .stopped: ([.stopping, .starting, .running, .error], .stopped),
        .reset: ([.running, .stopped, .error, .quarantined], .resetting),
        .resetRunning: ([.resetting], .running),
        .resetStopped: ([.resetting], .stopped),
        .quarantine: ([.running], .quarantined),
        .resetFailed: ([.resetting], .quarantined),
        .fail: (Set(notDeleting), .error),
        .delete: (Set(notDeleting), .deleting),
        .observedRunning: ([.running, .starting, .stopped, .error, .resetting], .running),
        .observedStopped: ([.running, .starting, .stopping, .stopped, .resetting, .quarantined, .error], .stopped),
    ]

    public static func canApply(_ event: DeviceEvent, to state: DeviceState) -> Bool {
        table[event]?.from.contains(state) ?? false
    }

    public static func next(from state: DeviceState, on event: DeviceEvent) throws -> DeviceState {
        guard let rule = table[event], rule.from.contains(state) else {
            throw TransitionError(state: state, event: event)
        }
        return rule.to
    }
}
