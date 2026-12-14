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
    private let readinessPolicy: ReadinessPolicy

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
            let udid = try udid(record)
            try await backend.boot(udid: udid)
            let readiness = try await waitUntilReady(udid)
            try apply(.started, to: &record)
            if !readiness.isReady { try quarantine(&record, readiness, event: .quarantine) }
            return record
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
                let readiness = try await waitUntilReady(udid)
                if !readiness.isReady { try quarantine(&record, readiness, event: .resetFailed) }
                else { try apply(.resetRunning, to: &record) }
                return record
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

    /// Polls until the device is ready or `readinessPolicy.timeout` passes. Returns the last reading; throws when
    /// SpringBoard never came up (the screen and input would not work).
    private func waitUntilReady(_ udid: String) async throws -> Readiness {
        let deadline = Date().addingTimeInterval(readinessPolicy.timeout)
        var last = try await backend.readiness(udid: udid)
        while !last.isReady && Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(max(readinessPolicy.pollInterval, 0.001) * 1_000_000_000))
            last = try await backend.readiness(udid: udid)
        }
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
