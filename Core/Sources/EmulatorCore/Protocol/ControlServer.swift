import Foundation

/// Headless mode's control endpoint: `devicelab-emu/1` on a loopback TCP port, JSON lines, over `DeviceManager`.
///
/// One process serves every device DeviceLab made. A connection must say `hello` with the launch's token before
/// anything else. Everything the protocol does to a device goes through the manager, so the window and headless mode
/// stay two clients of one core.
public final class EmulatorControlServer: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var token: String
        /// 0: the system picks a free port.
        public var port: Int
        public var name: String
        public var version: String
        /// Mirror the emulator's log to standard error (the launch does; tests do not).
        public var mirrorLogs: Bool
        /// The pause between two pictures on a frames socket.
        public var framesInterval: TimeInterval
        /// How long `shutdown` lets a device stop before it gives up waiting.
        public var stopTimeout: TimeInterval

        public init(
            token: String, port: Int = 0, name: String = EmulatorControlProtocol.emulatorName,
            version: String = EmulatorVersion.current, mirrorLogs: Bool = false, framesInterval: TimeInterval = 0.08,
            stopTimeout: TimeInterval = 30
        ) {
            self.token = token
            self.port = port
            self.name = name
            self.version = version
            self.mirrorLogs = mirrorLogs
            self.framesInterval = framesInterval
            self.stopTimeout = stopTimeout
        }
    }

    public let manager: DeviceManager
    public let logs: EmulatorLogs
    let configuration: Configuration
    let hub = EventHub()
    let gates = Gates()
    private var listener: TCPListener?
    private(set) var frames: FramesServer?
    private let lock = NSLock()
    private var bridges: [String: GuestBridge] = [:]
    private var catalogCache: (catalog: ProtocolCatalog, at: Date)?
    private var catalogProblem: String?
    private let signal = AsyncStream<Void>.makeStream()
    private var shuttingDown = false

    public init(manager: DeviceManager, configuration: Configuration) {
        self.manager = manager
        self.configuration = configuration
        logs = EmulatorLogs(mirrorToStandardError: configuration.mirrorLogs)
        logs.hide(configuration.token)
    }

    /// The control port, once `start()` has run.
    public var port: Int { listener?.port ?? 0 }

    // MARK: Start and stop

    /// Reads the catalog (so a Mac without Xcode's runtime fails here, before the ready line), then listens.
    public func start() async throws {
        Loopback.ignoreBrokenPipes()
        _ = try await catalog()
        let observed = self
        await manager.setObserver { event in observed.handle(event) }
        do {
            listener = try TCPListener(port: configuration.port)
            frames = try FramesServer(manager: manager, logs: logs, interval: configuration.framesInterval)
        } catch {
            throw ControlServerError.cannotListen("\(error)")
        }
        listener?.serve(name: "control") { [self] stream in serve(stream) }
        logs.append("Serving \(EmulatorControlProtocol.name) on \(Loopback.host):\(port).")
    }

    /// Returns once `shutdown` was asked for (by the protocol, or by `requestShutdown()`).
    public func waitForShutdown() async {
        for await _ in signal.stream { return }
    }

    public func requestShutdown() {
        signal.continuation.yield()
    }

    /// The end of the process: stops every running device (`stop` without force, given up on after `stopTimeout`),
    /// then closes every listener.
    private func beginShutdown() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let already = shuttingDown
        shuttingDown = true
        return !already
    }

    public func stopDevices() async {
        guard beginShutdown() else { return }
        let devices = ((try? await manager.controlDevices()) ?? []).filter {
            [.starting, .running, .quarantined].contains($0.state)
        }
        let manager = self.manager
        await withTaskGroup(of: Void.self) { group in
            for device in devices {
                group.addTask {
                    await withTaskGroup(of: Void.self) { race in
                        race.addTask { _ = try? await manager.stop(device.id) }
                        race.addTask { try? await Task.sleep(nanoseconds: UInt64(self.configuration.stopTimeout * 1e9)) }
                        _ = await race.next()
                        race.cancelAll()
                    }
                }
            }
        }
        close()
    }

    private func takeBridges() -> [GuestBridge] {
        lock.lock(); defer { lock.unlock() }
        let open = Array(bridges.values)
        bridges = [:]
        return open
    }

    func close() {
        listener?.close()
        frames?.close()
        for bridge in takeBridges() { bridge.close() }
        hub.closeAll()
    }

    // MARK: Catalog

    private func cachedCatalog() -> (catalog: ProtocolCatalog, at: Date)? {
        lock.lock(); defer { lock.unlock() }
        return catalogCache
    }

    private func remember(_ catalog: ProtocolCatalog?, problem: String?) {
        lock.lock(); defer { lock.unlock() }
        if let catalog { catalogCache = (catalog, Date()) }
        catalogProblem = problem
    }

    func catalog() async throws -> ProtocolCatalog {
        let cached = cachedCatalog()
        if let cached, Date().timeIntervalSince(cached.at) < 60 { return cached.catalog }
        do {
            let fresh = ProtocolCatalog(try await manager.catalog())
            remember(fresh, problem: nil)
            return fresh
        } catch {
            remember(nil, problem: "\(error)")
            if let cached { return cached.catalog }
            throw error
        }
    }

    var backendProblem: String? { lock.lock(); defer { lock.unlock() }; return catalogProblem }

    // MARK: Events

    /// What the manager did to a device, as the protocol says it: `quarantined` is `running` here (the runner not
    /// answering is the guest's health, not the emulator's) and `deleting` is no state.
    private func handle(_ event: ManagerEvent) {
        switch event {
        case let .state(record, previous, reason):
            guard let control = record.control, record.state != .deleting else { return }
            let state = Self.protocolState(record.state)
            let before = previous.map(Self.protocolState)
            guard state != before else { return }
            var data: [String: JSONValue] = [
                "device": .string(control.deviceID), "state": .string(state), "previous": before.map(JSONValue.string) ?? .null,
            ]
            if let reason { data["reason"] = .string(reason) }
            if state == "error" {
                data["error"] = ["code": "failed", "message": .string(record.lastError ?? "The device failed.")]
            }
            logs.append("State: \(before ?? "new") -> \(state)\(reason.map { " (\($0))" } ?? "").", device: control.deviceID)
            if state != "running" { releaseEndpoints(of: control.deviceID) }
            hub.publish(event: "state", data: data, device: control.deviceID)
        case let .progress(record, stage, fraction, message):
            guard let control = record.control else { return }
            var data: [String: JSONValue] = [
                "device": .string(control.deviceID), "stage": .string(stage),
                "fraction": fraction.map(JSONValue.double) ?? .null,
            ]
            if let message { data["message"] = .string(message) }
            hub.publish(event: "progress", data: data, device: control.deviceID)
        }
    }

    static func protocolState(_ state: DeviceState) -> String {
        switch state {
        case .quarantined: return "running"
        case .deleting: return "stopping"
        default: return state.rawValue
        }
    }

    /// The screen and the guest bridge live until the device stops.
    func releaseEndpoints(of deviceID: String) {
        frames?.tearDown(deviceID: deviceID)
        lock.lock()
        let bridge = bridges.removeValue(forKey: deviceID)
        lock.unlock()
        bridge?.close()
    }

    func bridge(for record: DeviceRecord) throws -> GuestBridge {
        guard let deviceID = record.control?.deviceID else { throw EmuError.notFound("No device with that id.") }
        lock.lock(); defer { lock.unlock() }
        if let existing = bridges[deviceID] { return existing }
        let id = record.id
        let manager = self.manager
        let made = try GuestBridge {
            if case let .success(endpoint) = blockingAwait({ try await manager.runnerEndpoint(id) }) { return endpoint?.port }
            return nil
        }
        bridges[deviceID] = made
        return made
    }

    // MARK: Connections

    /// Runs on the connection's own thread: reads lines, and hands each to the session in order.
    private func serve(_ stream: TCPStream) {
        let connection = ControlConnection(stream: stream)
        let (lines, continuation) = AsyncStream<[UInt8]>.makeStream()
        let session = ControlSession(server: self, connection: connection)
        Task { [self] in
            for await line in lines { await session.process(line) }
            hub.remove(connection)
        }
        var buffer: [UInt8] = []
        var scanned = 0
        reading: while true {
            let chunk = stream.read()
            if chunk.isEmpty { break }
            buffer += chunk
            while let newline = buffer[scanned...].firstIndex(of: 10) {
                if newline > EmulatorControlProtocol.messageLimit { break reading }
                var line = Array(buffer[0..<newline])
                if line.last == 13 { line.removeLast() }
                if !line.isEmpty { continuation.yield(line) }
                buffer.removeFirst(newline + 1)
                scanned = 0
            }
            scanned = buffer.count
            // A line past the limit cannot be trusted to be framed: close, answer nothing.
            if buffer.count > EmulatorControlProtocol.messageLimit { break }
        }
        continuation.finish()
        connection.close()
    }
}

/// One control connection's conversation: the envelope, the authentication, the check order, then the method.
final class ControlSession: @unchecked Sendable {
    private let server: EmulatorControlServer
    private let connection: ControlConnection
    private var authenticated = false

    init(server: EmulatorControlServer, connection: ControlConnection) {
        self.server = server
        self.connection = connection
    }

    private func respond(_ id: JSONValue, result: JSONValue) {
        connection.send(.object(["id": id, "result": result]))
    }

    private func respond(_ id: JSONValue, error: EmuError) {
        connection.send(.object(["id": id, "error": error.json]))
    }

    /// The checks of "Check order", one request at a time in arrival order.
    func process(_ line: [UInt8]) async {
        // 1. unreadable
        guard let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(line)), case let .object(request) = parsed,
            case let .int(number)? = request["id"]
        else {
            return respond(.null, error: .badParams("The request is not a JSON object with an integer id."))
        }
        let id = JSONValue.int(number)
        // 2. method
        guard case let .string(method)? = request["method"] else {
            return respond(id, error: EmuError("unknown_method", "The request names no method."))
        }
        // 3. params
        var params = Params()
        if let raw = request["params"] {
            guard case let .object(object) = raw else { return respond(id, error: .badParams("params must be an object.")) }
            params = Params(object)
        }
        // 4. authentication
        if method == "hello" { return await hello(id, params) }
        guard authenticated else {
            return respond(id, error: EmuError("unauthorized", "Say hello with the launch token first."))
        }
        // 5. the method's name
        guard EmulatorControlProtocol.defined.contains(method) else {
            return respond(id, error: EmuError("unknown_method", "There is no method \(method) in devicelab-emu/1."))
        }
        guard EmulatorControlProtocol.alwaysServed.contains(method) || EmulatorControlProtocol.capabilities.contains(method)
        else {
            return respond(id, error: .unsupported("This emulator does not serve \(method)."))
        }
        // 6. parameters that need no device
        let prepared: Prepared
        do { prepared = try server.prepare(method, params) } catch let error as EmuError {
            return respond(id, error: error)
        } catch {
            return respond(id, error: .failed("\(error)"))
        }
        switch prepared {
        case .immediate(let work):
            await run(id, device: nil, work)
        case .device(let device, let work):
            let session = self
            await server.gates.enqueue(device) { await session.run(id, device: device, work) }
        }
    }

    /// Runs one method. The response is written before the events about what it started (held until then), and the
    /// rest of a long operation (`after`) goes on only once the response is out.
    private func run(_ id: JSONValue, device: String?, _ work: () async throws -> Outcome) async {
        if let device { connection.hold(device) }
        var after: (@Sendable () async -> Void)?
        do {
            let outcome = try await work()
            respond(id, result: outcome.result)
            after = outcome.after
        } catch let error as EmuError {
            respond(id, error: error)
        } catch let error as DeviceManagerError {
            respond(id, error: Self.map(error))
        } catch let error as BackendError {
            respond(id, error: .failed(error.description))
        } catch {
            respond(id, error: .failed("\(error)"))
        }
        if let device { connection.release(device) }
        if let after { Task { await after() } }
    }

    static func map(_ error: DeviceManagerError) -> EmuError {
        switch error {
        case .unknownDevice: return .notFound("No device with that id.")
        case .transition(let transition):
            return .invalidState(EmulatorControlServer.protocolState(transition.state), transition.description)
        }
    }

    // MARK: hello

    private func hello(_ id: JSONValue, _ params: Params) async {
        if authenticated { return respond(id, error: .badParams("hello was already said on this connection.")) }
        // The token first, then the protocol. A missing, wrong or non-string token closes the connection.
        guard case let .string(token)? = params.object["token"], constantTimeEquals(token, server.configuration.token) else {
            respond(id, error: EmuError("unauthorized", "Missing or wrong token."))
            connection.close()
            return
        }
        guard case let .string(requested)? = params.object["protocol"], requested == EmulatorControlProtocol.name else {
            return respond(
                id, error: .unsupported("This emulator speaks \(EmulatorControlProtocol.name) only."))
        }
        do {
            let result = try await server.helloResult()
            authenticated = true
            server.hub.add(connection)
            connection.sendHelloResult(.object(["id": id, "result": result]))
        } catch {
            respond(id, error: .failed("The emulator cannot list what it can make: \(error)"))
        }
    }
}

/// What a method answers: the result, and the rest of the work when the answer is only that it began.
struct Outcome {
    var result: JSONValue
    var after: (@Sendable () async -> Void)?

    init(_ result: JSONValue, after: (@Sendable () async -> Void)? = nil) {
        self.result = result
        self.after = after
    }
}

/// A request that passed the checks that need no device: work to run now, or work about one device, queued behind the
/// earlier requests about it.
enum Prepared {
    case immediate(() async throws -> Outcome)
    case device(String, () async throws -> Outcome)
}
