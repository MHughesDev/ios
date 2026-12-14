import Foundation

/// The loopback HTTP transport of devicelab-guest/1 on iOS (guest-protocol.md, "iOS: HTTP on loopback"): each
/// request is one `POST /rpc` whose body is the JSON request and which carries the token as
/// `Authorization: Bearer <token>`; the response body is the JSON response. A missing or wrong token gets HTTP 401
/// with an `unauthorized` body; every other protocol response, errors included, is HTTP 200. Other statuses mean
/// the HTTP request itself was wrong (path, method, size, framing).
///
/// HTTP/1.1 with `Content-Length` bodies and keep-alive. No chunked bodies, no TLS (loopback only). A request that
/// carries an `Origin` header (a web page) is refused with 403: DeviceLab never sends one.
public struct HTTPRequest: Equatable {
    public let method: String
    public let path: String
    /// Header names lowercased.
    public let headers: [String: String]
    public let body: Data

    public init(method: String, path: String, headers: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }

    /// HTTP/1.1 keeps the connection open unless the client says `Connection: close`.
    public var keepAlive: Bool {
        headers["connection"]?.lowercased() != "close"
    }
}

public struct HTTPResponse: Equatable {
    public let status: Int
    public let body: Data
    public let contentType: String
    public var close: Bool

    public init(status: Int, body: Data, contentType: String = "application/json", close: Bool = false) {
        self.status = status
        self.body = body
        self.contentType = contentType
        self.close = close
    }

    public static func text(_ status: Int, _ message: String, close: Bool = false) -> HTTPResponse {
        HTTPResponse(status: status, body: Data((message + "\n").utf8), contentType: "text/plain; charset=utf-8",
                     close: close)
    }

    public func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(HTTPResponse.reason(status))\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += close ? "Connection: close\r\n" : "Connection: keep-alive\r\n"
        head += "\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 431: return "Request Header Fields Too Large"
        case 501: return "Not Implemented"
        case 505: return "HTTP Version Not Supported"
        default: return "Error"
        }
    }
}

/// Incremental HTTP/1.1 request parser for one connection: feed it bytes as they arrive, take complete requests out.
public struct HTTPRequestParser {
    public enum Event: Equatable {
        case request(HTTPRequest)
        /// The bytes cannot be parsed: answer with this response and close the connection.
        case reject(HTTPResponse)
    }

    public static let defaultMaxHeaderBytes = 16 * 1024
    public static let defaultMaxBodyBytes = 4 * 1024 * 1024  // the protocol's message limit

    public let maxHeaderBytes: Int
    public let maxBodyBytes: Int
    private var buffer = Data()
    private var failed = false

    public init(maxHeaderBytes: Int = defaultMaxHeaderBytes, maxBodyBytes: Int = defaultMaxBodyBytes) {
        self.maxHeaderBytes = maxHeaderBytes
        self.maxBodyBytes = maxBodyBytes
    }

    /// Adds `data` and returns every request it completes (pipelined requests in order). After a `.reject` the
    /// parser takes nothing more.
    public mutating func feed(_ data: Data) -> [Event] {
        guard !failed else { return [] }
        buffer.append(data)
        var events: [Event] = []
        while let event = next() {
            events.append(event)
            if case .reject = event {
                failed = true
                buffer.removeAll()
                break
            }
        }
        return events
    }

    private static let crlfcrlf = Data("\r\n\r\n".utf8)

    private mutating func next() -> Event? {
        guard let headEnd = buffer.range(of: HTTPRequestParser.crlfcrlf) else {
            if buffer.count > maxHeaderBytes { return .reject(.text(431, "request headers too large", close: true)) }
            return nil
        }
        let headLength = headEnd.lowerBound - buffer.startIndex
        if headLength > maxHeaderBytes { return .reject(.text(431, "request headers too large", close: true)) }
        guard let head = String(data: buffer[buffer.startIndex..<headEnd.lowerBound], encoding: .utf8) else {
            return .reject(.text(400, "request head is not UTF-8", close: true))
        }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, parts[1].hasPrefix("/") else {
            return .reject(.text(400, "malformed request line", close: true))
        }
        guard parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0" else {
            return .reject(.text(505, "only HTTP/1.1 is served", close: true))
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else {
                return .reject(.text(400, "malformed header line", close: true))
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(" ") else {
                return .reject(.text(400, "malformed header name", close: true))
            }
            if name == "content-length", let prev = headers[name], prev != value {
                return .reject(.text(400, "conflicting Content-Length headers", close: true))
            }
            headers[name] = value
        }
        if headers["transfer-encoding"] != nil {
            return .reject(.text(501, "chunked bodies are not supported; send Content-Length", close: true))
        }
        var length = 0
        if let raw = headers["content-length"] {
            guard let n = Int(raw), n >= 0 else {
                return .reject(.text(400, "bad Content-Length", close: true))
            }
            length = n
        } else if parts[0] == "POST" {
            return .reject(.text(411, "Content-Length is required", close: true))
        }
        if length > maxBodyBytes { return .reject(.text(413, "request body too large", close: true)) }
        let bodyStart = headEnd.upperBound
        guard buffer.endIndex - bodyStart >= length else { return nil }
        let body = Data(buffer[bodyStart..<(bodyStart + length)])
        buffer = Data(buffer[(bodyStart + length)...])
        var request = HTTPRequest(method: String(parts[0]), path: String(parts[1]), headers: headers, body: body)
        if parts[2] == "HTTP/1.0", headers["connection"]?.lowercased() != "keep-alive" {
            var h = headers
            h["connection"] = "close"
            request = HTTPRequest(method: request.method, path: request.path, headers: h, body: body)
        }
        return .request(request)
    }
}

/// Routes one HTTP request: `POST /rpc` with the right `Authorization: Bearer <token>` goes to the dispatcher,
/// everything else is answered here.
public struct RPCHTTPRouter {
    public static let path = "/rpc"

    /// What to do with a request.
    public enum Route: Equatable {
        /// Dispatch this (parsed or failed-to-parse) RPC request, with a fresh pre-authenticated Session, and send
        /// its JSON response with status 200.
        case dispatch(Result<RPCRequest, RPCFailure>)
        /// Send this HTTP response instead.
        case respond(HTTPResponse)
    }

    private let tokenMatches: (String) -> Bool

    /// `tokenMatches`: a constant-time check of a candidate token (`Dispatcher.tokenMatches`).
    public init(tokenMatches: @escaping (String) -> Bool) {
        self.tokenMatches = tokenMatches
    }

    public func route(_ request: HTTPRequest) -> Route {
        if request.headers["origin"] != nil {
            return .respond(.text(403, "requests from web pages are refused", close: !request.keepAlive))
        }
        let path = request.path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? request.path
        guard path == RPCHTTPRouter.path else {
            return .respond(.text(404, "not found; POST JSON requests to /rpc", close: !request.keepAlive))
        }
        guard request.method == "POST" else {
            return .respond(.text(405, "use POST", close: !request.keepAlive))
        }
        // Over HTTP the bearer comes first (guest-protocol.md, "iOS: HTTP on loopback"): a request without a valid
        // header gets 401 whatever its body holds, an unreadable one included, and its envelope is never checked.
        // The body is read only for the integer id the 401 body echoes (null when it has none).
        guard let auth = request.headers["authorization"], auth.hasPrefix("Bearer "),
              tokenMatches(String(auth.dropFirst("Bearer ".count)).trimmingCharacters(in: .whitespaces))
        else {
            let error = GuestError(.unauthorized, "missing or wrong Authorization: Bearer token")
            let rid = RPCHTTPRouter.requestID(request.body)
            return .respond(HTTPResponse(status: 401, body: RPCResponse.error(id: rid, error).encoded(),
                                         close: !request.keepAlive))
        }
        // Only an authenticated request gets the envelope checks; their errors are protocol responses (status 200).
        return .dispatch(RPCRequest.parse(request.body))
    }

    /// The 200 response that carries a JSON response body.
    public func response(_ body: JSON, for request: HTTPRequest) -> HTTPResponse {
        HTTPResponse(status: 200, body: body.encoded(), close: !request.keepAlive)
    }

    /// The `timeout` error for a request the runner did not answer within its time limit.
    public func timeoutResponse(_ parsed: Result<RPCRequest, RPCFailure>, after ms: Int,
                                for request: HTTPRequest) -> HTTPResponse
    {
        response(RPCResponse.error(id: id(parsed), GuestError(.timeout, "no answer within \(ms) ms")), for: request)
    }

    /// Answers one HTTP request the way the loopback server does: route it, dispatch an RPC request with a fresh
    /// pre-authenticated Session, and wrap the response (status 200). `perform` runs the dispatch where the driver
    /// needs it (the XCUITest server: on the main thread, within `timeoutMs`) and returns nil when the time limit
    /// passed, which is answered with `timeout`.
    public func answer(_ request: HTTPRequest, dispatcher: Dispatcher, timeoutMs: Int,
                       perform: RPCHTTPConnection.Perform) -> HTTPResponse
    {
        switch route(request) {
        case let .respond(r):
            return r
        case let .dispatch(parsed):
            let session = Session(preauthenticated: true)
            guard let value = perform({ dispatcher.handle(parsed: parsed, session: session) }) else {
                return timeoutResponse(parsed, after: timeoutMs, for: request)
            }
            return response(value, for: request)
        }
    }

    /// The integer `id` of an unauthenticated body, for its 401 response only; nil (JSON null) when it has none.
    static func requestID(_ body: Data) -> Int? {
        guard let value = try? JSON.decode(body), let obj = value.objectValue else { return nil }
        return obj["id"]?.intValue
    }

    private func id(_ parsed: Result<RPCRequest, RPCFailure>) -> Int? {
        switch parsed {
        case let .success(r): return r.id
        case let .failure(f): return f.id
        }
    }
}

/// One TCP connection of the loopback HTTP transport, free of any socket API: bytes in, responses out, in order.
/// The XCUITest server (RunnerUITests/LoopbackServer.swift) feeds it what it receives and writes back what it
/// returns; the conformance tests feed it the bytes DeviceLab would send.
public struct RPCHTTPConnection {
    /// Runs the dispatch closure where the driver needs it and returns its value, or nil when the time limit passed.
    public typealias Perform = (@escaping () -> JSON) -> JSON?

    public let dispatcher: Dispatcher
    public let router: RPCHTTPRouter
    public let timeoutMs: Int
    private var parser: HTTPRequestParser
    private var closed = false

    public init(dispatcher: Dispatcher, timeoutMs: Int, parser: HTTPRequestParser = HTTPRequestParser()) {
        self.dispatcher = dispatcher
        self.timeoutMs = timeoutMs
        self.parser = parser
        router = RPCHTTPRouter(tokenMatches: dispatcher.tokenMatches)
    }

    /// Adds received bytes and returns the responses to write, in order. A response with `close` is the last one:
    /// the caller writes it and closes the connection, and nothing after it is read or dispatched.
    public mutating func feed(_ data: Data, perform: Perform) -> [HTTPResponse] {
        guard !closed else { return [] }
        var out: [HTTPResponse] = []
        for event in parser.feed(data) {
            let response: HTTPResponse
            switch event {
            case let .reject(r): response = r
            case let .request(req):
                response = router.answer(req, dispatcher: dispatcher, timeoutMs: timeoutMs, perform: perform)
            }
            out.append(response)
            if response.close {
                closed = true
                break
            }
        }
        return out
    }
}
