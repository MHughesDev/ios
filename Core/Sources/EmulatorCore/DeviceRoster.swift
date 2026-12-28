import Foundation

/// What changed between two reads of the device store (IOS-E8). The windows (the phone, the device manager) hear about
/// renames and deletes from one shared `DeviceStoreObserver` instead of each holding a manager of its own.
public enum DeviceChange: Equatable, Sendable {
    case added(DeviceRecord)
    case renamed(id: UUID, name: String)
    case stateChanged(id: UUID, state: DeviceState)
    case removed(id: UUID)

    public var deviceID: UUID {
        switch self {
        case .added(let record): return record.id
        case .renamed(let id, _), .stateChanged(let id, _), .removed(let id): return id
        }
    }

    /// The changes that turn `old` into `new`: removals first, then additions, then renames and state changes.
    public static func diff(old: [DeviceRecord], new: [DeviceRecord]) -> [DeviceChange] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [DeviceChange] = old.filter { after[$0.id] == nil }.map { .removed(id: $0.id) }
        for record in new {
            guard let earlier = before[record.id] else {
                out.append(.added(record))
                continue
            }
            if earlier.name != record.name { out.append(.renamed(id: record.id, name: record.name)) }
            if earlier.state != record.state { out.append(.stateChanged(id: record.id, state: record.state)) }
        }
        return out
    }
}

/// What the phone window does about a change to the device store while it shows `following`.
public enum PhoneFollowAction: Equatable, Sendable {
    case nothing
    /// The device it shows was renamed.
    case rename(String)
    /// The device it shows was deleted and another exists: show that one.
    case switchTo(DeviceRecord)
    /// The device it shows was deleted and none is left.
    case noDevice
}

public enum PhoneFollow {
    /// Resume the last window device if possible. DeviceLab owns its own devices.
    public static func preferred(in records: [DeviceRecord], lastID: UUID? = nil) -> DeviceRecord? {
        // Older versions left unallocated records behind after a failed create.
        // A failed boot still has a UDID and can be retried normally.
        let local = records.filter { $0.control == nil && !($0.state == .error && $0.simulatorUDID == nil) }
        return local.first { $0.id == lastID } ?? local.first { $0.state == .running } ?? local.first
    }

    /// `remaining` is the store after the changes. A delete wins over a rename in the same batch.
    public static func react(to changes: [DeviceChange], following id: UUID?, remaining: [DeviceRecord]) -> PhoneFollowAction {
        guard let id else { return .nothing }
        if changes.contains(.removed(id: id)) {
            let next = preferred(in: remaining)
            return next.map(PhoneFollowAction.switchTo) ?? .noDevice
        }
        if changes.contains(where: {
            if case let .stateChanged(changedID, _) = $0 { return changedID == id }
            return false
        }), let latest = remaining.first(where: { $0.id == id }) {
            return .switchTo(latest)
        }
        for change in changes.reversed() {
            if case let .renamed(renamedID, name) = change, renamedID == id { return .rename(name) }
        }
        return .nothing
    }
}

/// The one watcher of the device store. It reads the store every `interval`, and tells every subscriber what changed
/// since the last read. Whoever changes a device (a manager in this process, `ios-emulator --headless`, another
/// window) is seen the same way, so no window needs a manager of its own to hear about it.
public actor DeviceStoreObserver {
    private let store: DeviceStore
    private let interval: TimeInterval
    private var known: [DeviceRecord]
    private var subscribers: [UUID: AsyncStream<[DeviceChange]>.Continuation] = [:]
    private var loop: Task<Void, Never>?

    public init(store: DeviceStore, interval: TimeInterval = 1) {
        self.store = store
        self.interval = interval
        known = (try? store.list()) ?? []
    }

    /// The batches of changes from now on. The stream ends when its consumer stops iterating.
    public func changes() -> AsyncStream<[DeviceChange]> {
        let key = UUID()
        let (stream, continuation) = AsyncStream<[DeviceChange]>.makeStream()
        subscribers[key] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(key) }
        }
        return stream
    }

    private func unsubscribe(_ key: UUID) { subscribers[key] = nil }

    /// Reads the store now and tells the subscribers. Returns what changed.
    @discardableResult
    public func poll() -> [DeviceChange] {
        guard let current = try? store.list() else { return [] }
        let changes = DeviceChange.diff(old: known, new: current)
        known = current
        if !changes.isEmpty { for continuation in subscribers.values { continuation.yield(changes) } }
        return changes
    }

    /// Starts polling every `interval`. Idempotent.
    public func start() {
        guard loop == nil else { return }
        let nanoseconds = UInt64(max(interval, 0.01) * 1_000_000_000)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: nanoseconds)
                guard let self else { return }
                await self.poll()
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }
}
