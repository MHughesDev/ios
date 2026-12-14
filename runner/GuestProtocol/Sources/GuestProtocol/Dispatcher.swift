import Foundation

/// A method handler: takes the request's params, returns its result or throws a `GuestError`.
public typealias MethodHandler = ([String: JSON]) throws -> JSON

/// The capability registry: every method the runner answers, each under the capability that gates it.
///
/// `hello` reports exactly the capabilities registered here, so the runner advertises only what it implements;
/// DeviceLab gates its use of a method on the capability, never on the iOS version. Core methods (`health`) are
/// registered without a capability: every runner answers them.
public final class MethodRegistry {
    private struct Entry {
        let capability: String?
        let handler: MethodHandler
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Registers `method`. `capability` nil: a core method, not advertised.
    public func register(_ method: String, capability: String?, _ handler: @escaping MethodHandler) {
        precondition(method != "hello", "hello is answered by the dispatcher")
        precondition(entries[method] == nil, "\(method) is registered twice")
        entries[method] = Entry(capability: capability, handler: handler)
    }

    /// The capabilities to advertise in `hello`, sorted.
    public var capabilities: [String] {
        Array(Set(entries.values.compactMap(\.capability))).sorted()
    }

    public var methods: [String] { entries.keys.sorted() }

    func handler(for method: String) -> MethodHandler? { entries[method]?.handler }
}

/// Per-connection state. DeviceLab calls `hello` first on a connection; every other method on that connection is
/// refused with `unauthorized` until a `hello` with the right token succeeded.
public final class Session {
    public private(set) var authenticated = false

    public init() {}

    func markAuthenticated() { authenticated = true }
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
        guard let proto = req.params["protocol"]?.stringValue else {
            return RPCResponse.error(id: req.id, .badParams("protocol must be a string"))
        }
        guard proto == guestProtocolVersion else {
            return RPCResponse.error(
                id: req.id, .unsupported("this runner speaks \(guestProtocolVersion), not \(proto)"))
        }
        guard let given = req.params["token"]?.stringValue, constantTimeEqual(Array(given.utf8), token) else {
            return RPCResponse.error(id: req.id, GuestError(.unauthorized, "wrong token"))
        }
        session.markAuthenticated()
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
