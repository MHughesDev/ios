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

/// The core both clients use: the window and headless mode create, start, stop, reset and delete devices only
/// through this type. It applies the lifecycle, keeps the records and calls the backend.
public actor DeviceManager {
    public let store: DeviceStore
    private let backend: any SimulatorBackend

    public init(store: DeviceStore, backend: any SimulatorBackend) {
        self.store = store
        self.backend = backend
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

    /// Creates a record in `creating`, makes the simulator and leaves the device `stopped`, or `error` if the
    /// backend failed.
    @discardableResult
    public func create(name: String, spec: DeviceSpec) async throws -> DeviceRecord {
        try spec.validate()
        var record = DeviceRecord(name: name, spec: spec)
        try store.save(record)
        do {
            record.simulatorUDID = try await backend.create(name: name, spec: spec)
            return try apply(.created, to: &record)
        } catch let error as BackendError {
            return try failed(&record, error)
        }
    }

    @discardableResult
    public func start(_ id: UUID) async throws -> DeviceRecord {
        var record = try device(id)
        try apply(.start, to: &record)
        do {
            try await backend.boot(udid: try udid(record))
            return try apply(.started, to: &record)
        } catch let error as BackendError {
            return try failed(&record, error)
        }
    }

    @discardableResult
    public func stop(_ id: UUID) async throws -> DeviceRecord {
        var record = try device(id)
        try apply(.stop, to: &record)
        do {
            try await backend.shutdown(udid: try udid(record))
            return try apply(.stopped, to: &record)
        } catch let error as BackendError {
            return try failed(&record, error)
        }
    }

    /// Erases the simulator. A device that was booted is booted again; otherwise it stays stopped.
    @discardableResult
    public func reset(_ id: UUID) async throws -> DeviceRecord {
        var record = try device(id)
        let wasAlive = record.state.isAlive
        try apply(.reset, to: &record)
        do {
            let udid = try udid(record)
            if wasAlive { try await backend.shutdown(udid: udid) }
            try await backend.erase(udid: udid)
            if wasAlive {
                try await backend.boot(udid: udid)
                return try apply(.resetRunning, to: &record)
            }
            return try apply(.resetStopped, to: &record)
        } catch let error as BackendError {
            return try failed(&record, error)
        }
    }

    /// Deletes the simulator and the record.
    public func delete(_ id: UUID) async throws {
        var record = try device(id)
        try apply(.delete, to: &record)
        if let udid = record.simulatorUDID {
            do {
                if record.state.isAlive { try? await backend.shutdown(udid: udid) }
                try await backend.delete(udid: udid)
            } catch BackendError.unknownSimulator {
                // Already gone: deleting the record is all that is left.
            }
        }
        try store.remove(id: id)
    }

    private func udid(_ record: DeviceRecord) throws -> String {
        guard let udid = record.simulatorUDID else { throw BackendError.unknownSimulator("(none)") }
        return udid
    }

    @discardableResult
    private func apply(_ event: DeviceEvent, to record: inout DeviceRecord) throws -> DeviceRecord {
        do {
            record.state = try DeviceLifecycle.next(from: record.state, on: event)
        } catch let error as TransitionError {
            throw DeviceManagerError.transition(error)
        }
        if record.state != .error { record.lastError = nil }
        try store.save(record)
        return record
    }

    private func failed(_ record: inout DeviceRecord, _ error: BackendError) throws -> DeviceRecord {
        try apply(.fail, to: &record)
        record.lastError = error.description
        try store.save(record)
        return record
    }
}
