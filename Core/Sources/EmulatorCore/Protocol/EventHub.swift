import Foundation

/// One control connection: its socket, whether it has said `hello`, and the events held back while a request about
/// their device is being answered (the response goes out before the events about the change it started).
final class ControlConnection: @unchecked Sendable {
    let stream: TCPStream
    private let lock = NSLock()
    private var authenticated = false
    private var closed = false
    private var holds: [String: Int] = [:]
    private var pending: [(device: String?, line: [UInt8])] = []

    init(stream: TCPStream) { self.stream = stream }

    var isAuthenticated: Bool { lock.lock(); defer { lock.unlock() }; return authenticated }

    static func line(_ value: JSONValue) -> [UInt8] {
        [UInt8](value.encoded()) + [10]
    }

    /// Escaped text can exceed the message limit even when the UTF-8 text fits.
    static func responseLine(_ value: JSONValue) -> [UInt8] {
        let bytes = line(value)
        guard bytes.count - 1 > EmulatorControlProtocol.messageLimit, case let .object(response) = value else {
            return bytes
        }
        return line(.object(["id": response["id"] ?? .null, "error": EmuError.failed("Response too large.").json]))
    }

    /// Writes a response now.
    func send(_ value: JSONValue) {
        let bytes = ControlConnection.responseLine(value)
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        stream.write(bytes)
    }

    /// Writes the `hello` result, and from then on this connection gets events (those after this line, none before).
    func sendHelloResult(_ value: JSONValue) {
        let bytes = ControlConnection.line(value)
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        stream.write(bytes)
        authenticated = true
    }

    func deliver(_ line: [UInt8], device: String?) {
        lock.lock(); defer { lock.unlock() }
        guard authenticated, !closed else { return }
        if let device, holds[device, default: 0] > 0 {
            pending.append((device, line))
            return
        }
        stream.write(line)
    }

    /// While held, events about `device` wait for `release`.
    func hold(_ device: String) {
        lock.lock(); holds[device, default: 0] += 1; lock.unlock()
    }

    func release(_ device: String) {
        lock.lock(); defer { lock.unlock() }
        holds[device, default: 0] -= 1
        guard holds[device, default: 0] <= 0 else { return }
        holds[device] = nil
        var rest: [(device: String?, line: [UInt8])] = []
        for item in pending {
            if item.device == device, !closed { stream.write(item.line) } else { rest.append(item) }
        }
        pending = rest
    }

    /// Closes the socket after what was written.
    func close() {
        lock.lock()
        closed = true
        lock.unlock()
        stream.close()
    }
}

/// Every control connection that said `hello`; events go to all of them.
final class EventHub: @unchecked Sendable {
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: ControlConnection] = [:]

    func add(_ connection: ControlConnection) {
        lock.lock(); connections[ObjectIdentifier(connection)] = connection; lock.unlock()
    }

    func remove(_ connection: ControlConnection) {
        lock.lock(); connections[ObjectIdentifier(connection)] = nil; lock.unlock()
    }

    func publish(event: String, data: [String: JSONValue], device: String?) {
        let line = ControlConnection.line(.object(["event": .string(event), "data": .object(data)]))
        lock.lock(); let all = Array(connections.values); lock.unlock()
        for connection in all { connection.deliver(line, device: device) }
    }

    func closeAll() {
        lock.lock(); let all = Array(connections.values); connections = [:]; lock.unlock()
        for connection in all { connection.close() }
    }
}

/// Runs work in the order it was queued, one at a time, per key (a device id): requests about the same device are
/// checked and started in the order they arrived; different devices run at once.
actor Gates {
    private var tails: [String: (id: Int, task: Task<Void, Never>)] = [:]
    private var counter = 0

    func enqueue(_ key: String, _ work: @escaping @Sendable () async -> Void) {
        counter += 1
        let id = counter
        let previous = tails[key]?.task
        let task = Task { [weak self] in
            await previous?.value
            await work()
            await self?.finished(key, id)
        }
        tails[key] = (id, task)
    }

    private func finished(_ key: String, _ id: Int) {
        if tails[key]?.id == id { tails[key] = nil }
    }
}
