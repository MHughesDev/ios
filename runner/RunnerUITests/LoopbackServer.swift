import Foundation
import GuestProtocol
import Network

/// The runner's HTTP server: Network.framework on 127.0.0.1 only, one `POST /rpc` per request with the token as
/// `Authorization: Bearer` (GuestProtocol's HTTP transport). Each request is dispatched on the main thread, where XCUIElement calls must run; a request that
/// takes longer than the time limit is answered with `timeout` (the work itself still finishes on the main thread).
///
/// The Simulator shares the Mac's network stack, so DeviceLab on the host reaches this at 127.0.0.1:<port>.
final class LoopbackServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "devicelab.runner.listener")
    private let dispatcher: Dispatcher
    private let timeoutMs: Int
    private var connections: [ObjectIdentifier: ConnectionHandler] = [:]
    private(set) var failure: String?

    init(port: UInt16, dispatcher: Dispatcher, timeoutMs: Int) throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw ConfigError("bad port \(port)") }
        let params = NWParameters.tcp
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        listener = try NWListener(using: params)
        self.dispatcher = dispatcher
        self.timeoutMs = timeoutMs
    }

    /// Starts listening; returns once the listener is ready, or throws why it is not (e.g. the port is taken).
    func start(waitSeconds: Double = 10) throws {
        let ready = DispatchSemaphore(value: 0)
        var startError: String?
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                ready.signal()
            case let .failed(error):
                startError = "listener failed: \(error)"
                self?.failure = startError
                ready.signal()
            case let .waiting(error):
                // Waiting means the bind cannot happen now (e.g. the port is in use); do not wait for it to clear.
                startError = "listener cannot start: \(error)"
                self?.failure = startError
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + waitSeconds) == .success else {
            throw ConfigError("the listener did not become ready in \(waitSeconds) s")
        }
        if let startError { throw ConfigError(startError) }
    }

    func stop() {
        listener.cancel()
        queue.sync {
            for c in connections.values { c.cancel() }
            connections.removeAll()
        }
    }

    private func accept(_ conn: NWConnection) {
        let queue = self.queue
        let handler = ConnectionHandler(conn, dispatcher: dispatcher, timeoutMs: timeoutMs) { [weak self] h in
            let key = ObjectIdentifier(h)
            queue.async { [weak self] in _ = self?.connections.removeValue(forKey: key) }
        }
        connections[ObjectIdentifier(handler)] = handler
        handler.start()
    }
}

/// One TCP connection: its own parser, requests answered in order. Each request is authenticated by its bearer
/// header in the router and dispatched with a fresh pre-authenticated Session (HTTP has no connection state).
private final class ConnectionHandler {
    private let conn: NWConnection
    private let queue: DispatchQueue
    private let dispatcher: Dispatcher
    private let timeoutMs: Int
    private let router: RPCHTTPRouter
    private var parser = HTTPRequestParser()
    private let onClose: (ConnectionHandler) -> Void
    private var closed = false

    init(_ conn: NWConnection, dispatcher: Dispatcher, timeoutMs: Int, onClose: @escaping (ConnectionHandler) -> Void) {
        self.conn = conn
        self.dispatcher = dispatcher
        self.timeoutMs = timeoutMs
        self.onClose = onClose
        router = RPCHTTPRouter(tokenMatches: dispatcher.tokenMatches)
        queue = DispatchQueue(label: "devicelab.runner.connection")
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.finish()
            default: break
            }
        }
        conn.start(queue: queue)
        receive()
    }

    func cancel() { conn.cancel() }

    private func finish() {
        guard !closed else { return }
        closed = true
        onClose(self)
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                for event in self.parser.feed(data) {
                    let response: HTTPResponse
                    switch event {
                    case let .reject(r): response = r
                    case let .request(req): response = self.answer(req)
                    }
                    if response.close {
                        // The final message sends FIN after the response; then the connection is released.
                        self.conn.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                                       completion: .contentProcessed { [weak self] _ in self?.conn.cancel() })
                        return
                    }
                    self.conn.send(content: response.serialized(), completion: .contentProcessed { _ in })
                }
            }
            if isComplete || error != nil {
                self.conn.cancel()
                return
            }
            self.receive()
        }
    }

    /// Runs on this connection's queue; blocks it (not the main thread) until the main thread answers or the time
    /// limit passes.
    private func answer(_ req: HTTPRequest) -> HTTPResponse {
        switch router.route(req) {
        case let .respond(r):
            return r
        case let .dispatch(parsed):
            let done = DispatchSemaphore(value: 0)
            let box = ResultBox()
            let dispatcher = self.dispatcher
            let session = Session(preauthenticated: true)
            DispatchQueue.main.async {
                box.value = dispatcher.handle(parsed: parsed, session: session)
                done.signal()
            }
            guard done.wait(timeout: .now() + .milliseconds(timeoutMs)) == .success, let value = box.value else {
                return router.timeoutResponse(parsed, after: timeoutMs, for: req)
            }
            return router.response(value, for: req)
        }
    }
}

private final class ResultBox {
    var value: JSON?
}
