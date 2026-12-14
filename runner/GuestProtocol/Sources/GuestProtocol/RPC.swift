import Foundation

/// The protocol this runner speaks. Changing it is a change to DeviceLab's `docs/api/guest-protocol.md` (ADR-0029).
public let guestProtocolVersion = "devicelab-guest/1"

/// The error codes of devicelab-guest/1.
public enum ErrorCode: String, CaseIterable {
    case unauthorized
    case unknownMethod = "unknown_method"
    case badParams = "bad_params"
    case unsupported
    case failed
    case timeout
}

/// What a method handler (or the driver under it) throws to answer with a protocol error.
public struct GuestError: Error, Equatable {
    public let code: ErrorCode
    public let message: String

    public init(_ code: ErrorCode, _ message: String) {
        self.code = code
        self.message = message
    }

    public static func badParams(_ message: String) -> GuestError { GuestError(.badParams, message) }
    public static func failed(_ message: String) -> GuestError { GuestError(.failed, message) }
    public static func unsupported(_ message: String) -> GuestError { GuestError(.unsupported, message) }
}

/// One request: `{"id": int, "method": str, "params": {}}`.
public struct RPCRequest: Equatable {
    public let id: Int
    public let method: String
    public let params: [String: JSON]

    public init(id: Int, method: String, params: [String: JSON] = [:]) {
        self.id = id
        self.method = method
        self.params = params
    }

    /// Parses a request body and checks its envelope, in the order guest-protocol.md ("Messages") gives, before the
    /// method or anything else (over HTTP only once the bearer header has authenticated the request; on a stream
    /// before the `hello` token): (1) a body that is not JSON, not an object or without an integer `id`
    /// fails with `bad_params` and no id (sent as JSON null); (2) a `method` that is missing or not a string fails
    /// with `unknown_method` and the request's id; (3) a `params` that is present and not an object (`null`
    /// included) fails with `bad_params` and the request's id. Which method names exist is the dispatcher's call.
    public static func parse(_ body: Data) -> Result<RPCRequest, RPCFailure> {
        guard let value = try? JSON.decode(body), let obj = value.objectValue else {
            return .failure(RPCFailure(id: nil, error: .badParams("the body is not a JSON object")))
        }
        guard let id = obj["id"]?.intValue else {
            return .failure(RPCFailure(id: nil, error: .badParams("id must be an integer")))
        }
        guard let method = obj["method"]?.stringValue else {
            return .failure(RPCFailure(id: id, error: GuestError(.unknownMethod, "the request has no method name")))
        }
        var params: [String: JSON] = [:]
        switch obj["params"] {
        case nil: break
        case let .some(.object(p)): params = p
        default:
            return .failure(RPCFailure(id: id, error: .badParams("params must be an object")))
        }
        return .success(RPCRequest(id: id, method: method, params: params))
    }
}

/// A request that could not be parsed, with the id its error response carries.
public struct RPCFailure: Error, Equatable {
    public let id: Int?
    public let error: GuestError
}

/// Response bodies: `{"id", "result"}` or `{"id", "error": {"code", "message"}}`.
public enum RPCResponse {
    public static func result(id: Int?, _ result: JSON) -> JSON {
        ["id": id.map { .int($0) } ?? .null, "result": result]
    }

    public static func error(id: Int?, _ error: GuestError) -> JSON {
        [
            "id": id.map { .int($0) } ?? .null,
            "error": ["code": .string(error.code.rawValue), "message": .string(error.message)],
        ]
    }
}
