import Foundation

/// Every method name devicelab-guest/1 defines (guest-protocol.md, "Methods"). A defined method the runner does not
/// serve here gets `unsupported`; any other name gets `unknown_method` ("Capabilities").
public let protocolMethods: Set<String> = [
    "hello", "health", "exec", "push_file", "pull_file", "install_app", "list_apps", "launch_app", "terminate_app",
    "ui_tree", "open_url", "clipboard_get", "clipboard_set", "set_display_size", "tap", "type_text", "swipe", "alerts",
]

/// A method handler: takes the request's params, returns its result or throws a `GuestError`.
public typealias MethodHandler = ([String: JSON]) throws -> JSON

/// The capability registry: every method the runner answers. Each capability name is the method's name
/// (guest-protocol.md, "Capabilities").
///
/// `hello` reports exactly the methods registered here, so the runner advertises only what it implements; DeviceLab
/// gates its use of a method on the capability, never on the iOS version.
public final class MethodRegistry {
    private struct Entry {
        let handler: MethodHandler
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Registers `method`; it is advertised in `hello` under its own name.
    public func register(_ method: String, _ handler: @escaping MethodHandler) {
        precondition(method != "hello", "hello is answered by the dispatcher")
        precondition(entries[method] == nil, "\(method) is registered twice")
        entries[method] = Entry(handler: handler)
    }

    /// The capabilities to advertise in `hello`, sorted: every registered method plus `hello` itself (`hello` and
    /// `health` are always served, and always listed).
    public var capabilities: [String] { (methods + ["hello"]).sorted() }

    public var methods: [String] { entries.keys.sorted() }

    func handler(for method: String) -> MethodHandler? { entries[method]?.handler }
}

/// Authentication state for one connection (vsock) or one request (HTTP).
///
/// On a stream transport `hello` must succeed before any other method; a second `hello` gets `bad_params`. Over
/// HTTP the transport has already checked the `Authorization: Bearer` token of the request, so the HTTP server
/// makes a fresh `Session(preauthenticated: true)` per request: every method may be called, `hello` included, and
/// the header is the only authentication (`hello`'s `token` parameter is ignored; guest-protocol.md, "iOS: HTTP on
/// loopback").
public final class Session {
    public private(set) var authenticated: Bool
    public private(set) var helloDone = false
    /// The transport authenticated the request itself (the HTTP bearer header).
    public let preauthenticated: Bool

    public init(preauthenticated: Bool = false) {
        authenticated = preauthenticated
        self.preauthenticated = preauthenticated
    }

    func markHello() {
        authenticated = true
        helloDone = true
    }
}

/// Who this runner is, for `hello`.
public struct GuestIdentity: Equatable {
    public var name: String
    public var version: String
    public var osVersion: String

    public init(name: String, version: String, osVersion: String) {
        self.name = name
        self.version = version
        self.osVersion = osVersion
    }
}

/// Answers devicelab-guest/1 requests: framing of the JSON body, the handshake with its token check, and dispatch to
/// the registry. Synchronous and thread-agnostic: the caller decides where it runs (the XCUITest server runs it on
/// the main thread, where XCUIElement calls must be made).
public final class Dispatcher {
    public let identity: GuestIdentity
    public let registry: MethodRegistry
    private let token: [UInt8]

    /// `token`: the secret DeviceLab passed at launch; must not be empty.
    public init(token: String, identity: GuestIdentity, registry: MethodRegistry) {
        precondition(!token.isEmpty, "the runner token must not be empty")
        self.token = Array(token.utf8)
        self.identity = identity
        self.registry = registry
    }

    /// Whether `candidate` is the runner token (constant time).
    public func tokenMatches(_ candidate: String) -> Bool {
        constantTimeEqual(Array(candidate.utf8), token)
    }

    /// One request body in, one response body out.
    public func handle(body: Data, session: Session) -> Data {
        handle(parsed: RPCRequest.parse(body), session: session).encoded()
    }

    public func handle(parsed: Result<RPCRequest, RPCFailure>, session: Session) -> JSON {
        switch parsed {
        case let .failure(f): return RPCResponse.error(id: f.id, f.error)
        case let .success(req): return handle(req, session: session)
        }
    }

    public func handle(_ req: RPCRequest, session: Session) -> JSON {
        if req.method == "hello" {
            return hello(req, session: session)
        }
        guard session.authenticated else {
            return RPCResponse.error(id: req.id, GuestError(.unauthorized, "call hello with the runner token first"))
        }
        guard let handler = registry.handler(for: req.method) else {
            if protocolMethods.contains(req.method) {
                return RPCResponse.error(
                    id: req.id, .unsupported("\(req.method) is not among this runner's capabilities"))
            }
            return RPCResponse.error(id: req.id, GuestError(.unknownMethod, "unknown method \(req.method)"))
        }
        do {
            return RPCResponse.result(id: req.id, try handler(req.params))
        } catch let e as GuestError {
            return RPCResponse.error(id: req.id, e)
        } catch {
            return RPCResponse.error(id: req.id, .failed(String(describing: error)))
        }
    }

    private func hello(_ req: RPCRequest, session: Session) -> JSON {
        if session.helloDone {
            return RPCResponse.error(id: req.id, .badParams("hello was already said on this connection"))
        }
        // On a stream the token is checked before the protocol; over HTTP the bearer header already authenticated
        // the request and the token parameter is ignored.
        if !session.preauthenticated {
            guard let given = req.params["token"]?.stringValue, tokenMatches(given) else {
                return RPCResponse.error(id: req.id, GuestError(.unauthorized, "missing or wrong token"))
            }
        }
        guard let proto = req.params["protocol"]?.stringValue else {
            return RPCResponse.error(id: req.id, .badParams("protocol must be a string"))
        }
        guard proto == guestProtocolVersion else {
            return RPCResponse.error(
                id: req.id, .unsupported("this runner speaks \(guestProtocolVersion), not \(proto)"))
        }
        session.markHello()
        return RPCResponse.result(
            id: req.id,
            [
                "protocol": .string(guestProtocolVersion),
                "guest": ["name": .string(identity.name), "version": .string(identity.version)],
                "os": ["family": "ios", "version": .string(identity.osVersion)],
                "capabilities": .array(registry.capabilities.map { .string($0) }),
            ])
    }
}

/// Compares two byte strings in time that depends only on their lengths.
func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    var diff = UInt8(truncatingIfNeeded: a.count ^ b.count)
    let n = max(a.count, b.count)
    for i in 0..<n {
        let x = i < a.count ? a[i] : 0
        let y = i < b.count ? b[i] : 0
        diff |= x ^ y
    }
    return diff == 0 && a.count == b.count
}
