import Foundation

/// One device's frames endpoint for one run: its own bearer token, new at every start (`devicelab-emu/1`, "Frames
/// endpoints"). The sockets open on it close when the device stops.
final class FramesEndpoint: @unchecked Sendable {
    let deviceID: String
    let id: UUID
    let token: String
    let encodings = ["jpeg"]
    let width: Int
    let height: Int
    private let lock = NSLock()
    private var sockets: [WebSocketPeer] = []
    private var closed = false

    init(deviceID: String, id: UUID, width: Int, height: Int) {
        self.deviceID = deviceID
        self.id = id
        self.token = randomToken()
        self.width = width
        self.height = height
    }

    var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    func add(_ socket: WebSocketPeer) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return false }
        sockets.append(socket)
        return true
    }

    func remove(_ socket: WebSocketPeer) {
        lock.lock(); sockets.removeAll { $0 === socket }; lock.unlock()
    }

    /// The device stopped: end every socket.
    func close() {
        lock.lock()
        closed = true
        let open = sockets
        sockets = []
        lock.unlock()
        for socket in open { socket.close(code: 1001) }
    }
}

/// The server side of one WebSocket: writes are serialised so a close from another thread cannot split a frame.
final class WebSocketPeer: @unchecked Sendable {
    let stream: TCPStream
    private let lock = NSLock()
    private var closed = false

    init(stream: TCPStream) { self.stream = stream }

    @discardableResult
    func send(_ bytes: [UInt8]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return false }
        return stream.write(bytes)
    }

    func close(code: UInt16) {
        lock.lock()
        let wasClosed = closed
        closed = true
        lock.unlock()
        guard !wasClosed else { return }
        _ = stream.write(WebSocket.closeFrame(code: code))
        stream.close()
    }
}

/// The loopback WebSocket server behind `screen`'s `frames` descriptors: one listener, one path per device, JPEG
/// pictures polled from `DeviceManager.frame`. H.264 is not offered (ADR-0011 makes it optional).
final class FramesServer: @unchecked Sendable {
    let listener: TCPListener
    private let manager: DeviceManager
    private let logs: EmulatorLogs
    private let lock = NSLock()
    private var endpoints: [String: FramesEndpoint] = [:]
    /// The pause between two pictures.
    let interval: TimeInterval

    var port: Int { listener.port }

    init(manager: DeviceManager, logs: EmulatorLogs, interval: TimeInterval = 0.08) throws {
        self.manager = manager
        self.logs = logs
        self.interval = interval
        listener = try TCPListener()
        listener.serve(name: "frames") { [self] stream in handle(stream) }
    }

    func url(for endpoint: FramesEndpoint) -> String {
        "ws://\(Loopback.host):\(port)/screen/\(endpoint.deviceID)"
    }

    /// The endpoint of a running device: the same one while the device runs.
    func endpoint(deviceID: String, id: UUID, width: Int, height: Int) -> FramesEndpoint {
        lock.lock(); defer { lock.unlock() }
        if let existing = endpoints[deviceID], !existing.isClosed { return existing }
        let made = FramesEndpoint(deviceID: deviceID, id: id, width: width, height: height)
        endpoints[deviceID] = made
        logs.hide(made.token)
        return made
    }

    func tearDown(deviceID: String) {
        lock.lock()
        let endpoint = endpoints.removeValue(forKey: deviceID)
        lock.unlock()
        endpoint?.close()
    }

    func close() {
        lock.lock()
        let all = Array(endpoints.values)
        endpoints = [:]
        lock.unlock()
        for endpoint in all { endpoint.close() }
        listener.close()
    }

    private func lookup(_ deviceID: String) -> FramesEndpoint? {
        lock.lock(); defer { lock.unlock() }
        guard let endpoint = endpoints[deviceID], !endpoint.isClosed else { return nil }
        return endpoint
    }

    // MARK: One connection

    private func refuse(_ stream: TCPStream, _ status: Int, _ reason: String, extra: String = "") {
        let body = "\(reason)\n"
        let head = "HTTP/1.1 \(status) \(reason)\r\n\(extra)Content-Type: text/plain\r\nContent-Length: \(body.utf8.count)\r\n"
            + "Connection: close\r\n\r\n\(body)"
        stream.write(Array(head.utf8))
        stream.close()
    }

    private func readHead(_ stream: TCPStream) -> (head: String, rest: [UInt8])? {
        var buffer: [UInt8] = []
        let marker: [UInt8] = [13, 10, 13, 10]
        while buffer.count < 16 * 1024 {
            guard stream.waitReadable(timeout: 10) else { return nil }
            let chunk = stream.read()
            if chunk.isEmpty { return nil }
            buffer += chunk
            if let range = buffer.firstRange(of: marker) {
                return (String(decoding: buffer[0..<range.lowerBound], as: UTF8.self), Array(buffer[range.upperBound...]))
            }
        }
        return nil
    }

    private func handle(_ stream: TCPStream) {
        guard let (headText, rest) = readHead(stream), let head = HTTPRequestHead.parse(headText) else {
            return refuse(stream, 400, "Bad Request")
        }
        let prefix = "/screen/"
        guard head.method == "GET", head.path.hasPrefix(prefix),
            let endpoint = lookup(String(head.path.dropFirst(prefix.count)))
        else { return refuse(stream, 404, "Not Found") }
        guard let authorization = head.headers["authorization"], authorization.hasPrefix("Bearer "),
            constantTimeEquals(String(authorization.dropFirst("Bearer ".count)), endpoint.token)
        else { return refuse(stream, 401, "Unauthorized", extra: "WWW-Authenticate: Bearer\r\n") }
        let encoding = head.query["encoding"] ?? endpoint.encodings[0]
        guard endpoint.encodings.contains(encoding) else { return refuse(stream, 400, "Bad Request") }
        guard head.headers["upgrade"]?.lowercased() == "websocket",
            head.headers["connection"]?.lowercased().contains("upgrade") == true,
            head.headers["sec-websocket-version"] == "13", let key = head.headers["sec-websocket-key"], !key.isEmpty
        else { return refuse(stream, 400, "Bad Request") }
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(WebSocket.acceptKey(for: key))\r\n\r\n"
        guard stream.write(Array(response.utf8)) else { return stream.close() }
        let peer = WebSocketPeer(stream: stream)
        guard endpoint.add(peer) else { return peer.close(code: 1001) }
        defer { endpoint.remove(peer); peer.close(code: 1000) }
        stream_(endpoint, peer, initial: rest)
    }

    /// Sends the header, then a picture whenever the screen changed, until the peer or the device ends it.
    private func stream_(_ endpoint: FramesEndpoint, _ peer: WebSocketPeer, initial: [UInt8]) {
        var reader = WebSocket.Reader(limit: 64 * 1024)
        reader.feed(initial)
        func picture() -> Frame? {
            let id = endpoint.id
            let request = FrameRequest(format: .jpeg, quality: 0.7, maxWidth: 0)
            let manager = self.manager
            if case let .success(frame) = blockingAwait({ try await manager.frame(id, request: request) }) { return frame }
            return nil
        }
        guard let first = picture() else { return peer.close(code: 1011) }
        var size = (first.width, first.height)
        let header = "{\"type\":\"header\",\"encoding\":\"jpeg\",\"mime\":\"image/jpeg\",\"width\":\(size.0),\"height\":\(size.1)}"
        guard peer.send(WebSocket.text(header)), peer.send(WebSocket.frame(.binary, [UInt8](first.data))) else { return }
        var last = first.data
        var lastSent = Date()
        var failures = 0
        while !endpoint.isClosed {
            if peer.stream.waitReadable(timeout: interval) {
                let bytes = peer.stream.read()
                if bytes.isEmpty { return }
                reader.feed(bytes)
                do {
                    while let message = try reader.next() {
                        switch message.opcode {
                        case .close: return
                        case .ping: peer.send(WebSocket.frame(.pong, message.payload))
                        default: break  // `keyframe` and `view` ask for nothing a JPEG stream can do
                        }
                    }
                } catch { return peer.close(code: 1002) }
                continue
            }
            guard let frame = picture() else {
                failures += 1
                if failures >= 5 { return peer.close(code: 1011) }
                continue
            }
            failures = 0
            if frame.data == last && Date().timeIntervalSince(lastSent) < 2 { continue }
            if (frame.width, frame.height) != size {
                size = (frame.width, frame.height)
                guard peer.send(WebSocket.text("{\"type\":\"size\",\"width\":\(size.0),\"height\":\(size.1)}")) else { return }
            }
            guard peer.send(WebSocket.frame(.binary, [UInt8](frame.data))) else { return }
            last = frame.data
            lastSent = Date()
        }
    }
}

/// `guest_connect`'s listener for one device: a transparent byte stream to the runner's loopback HTTP port. Every TCP
/// connection to it is one new connection to the runner; when the runner is not there the connection is closed without
/// data.
final class GuestBridge: @unchecked Sendable {
    let listener: TCPListener
    var port: Int { listener.port }
    private let lock = NSLock()
    private var closed = false
    private var connections: [ObjectIdentifier: TCPStream] = [:]

    init(runnerPort: @escaping @Sendable () -> Int?) throws {
        listener = try TCPListener()
        listener.serve(name: "bridge") { [weak self] client in
            guard let self, self.register(client) else { return client.close() }
            defer { self.finish(client) }
            // Looking up a runner can involve a health probe. A stop while
            // waiting must never forward this client to the next boot.
            guard let port = runnerPort(), self.isOpen, let runner = TCPStream.connect(port: port) else { return }
            guard self.register(runner) else { return runner.close() }
            defer { self.finish(runner) }
            GuestBridge.pump(client, runner)
        }
    }

    private var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return !closed }

    private func register(_ stream: TCPStream) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return false }
        connections[ObjectIdentifier(stream)] = stream
        return true
    }

    private func finish(_ stream: TCPStream) {
        lock.lock()
        connections[ObjectIdentifier(stream)] = nil
        lock.unlock()
        stream.close()
    }

    func close() {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        closed = true
        let active = Array(connections.values)
        lock.unlock()
        listener.close()
        // Interrupt both sides, even when the worker is blocked on a write.
        // Only the worker closes its descriptors, so poll never sees a reused fd.
        for stream in active { stream.interrupt() }
    }

    /// Copies bytes both ways until either side ends or the device stops.
    private static func pump(_ a: TCPStream, _ b: TCPStream) {
        var descriptors = [pollfd(fd: a.fd, events: Int16(POLLIN), revents: 0), pollfd(fd: b.fd, events: Int16(POLLIN), revents: 0)]
        loop: while true {
            let ready = poll(&descriptors, 2, 1000)
            if ready < 0 && errno == EINTR { continue }
            if ready < 0 { break }
            for (index, from, to) in [(0, a, b), (1, b, a)] where descriptors[index].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                let bytes = from.read()
                if bytes.isEmpty { break loop }
                if !to.write(bytes) { break loop }
            }
        }
    }
}
