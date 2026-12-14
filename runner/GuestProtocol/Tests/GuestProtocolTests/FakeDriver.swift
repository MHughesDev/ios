import Foundation
@testable import GuestProtocol

/// A RunnerDriver that records calls and answers from fixed data.
final class FakeDriver: RunnerDriver {
    var capabilities: Set<RunnerCapability> = Set(RunnerCapability.allCases)
    var geometry = ScreenGeometry(widthPoints: 390, heightPoints: 844, scale: 3)
    var roots: [RawElement] = []
    var foreground = "com.apple.springboard"
    var alertList: [AlertInfo] = []
    var calls: [String] = []
    var failNext: Error?

    private func check() throws {
        if let e = failNext {
            failNext = nil
            throw e
        }
    }

    func healthInfo() throws -> [String: JSON] { ["app": .string(foreground)] }
    func screen() throws -> ScreenGeometry { geometry }

    func snapshot(bundleID: String?) throws -> (roots: [RawElement], app: String?) {
        try check()
        calls.append("snapshot \(bundleID ?? "-")")
        return (roots, bundleID ?? foreground)
    }

    func tap(x: Int, y: Int, holdMs: Int) throws {
        try check()
        calls.append("tap \(x) \(y) \(holdMs)")
    }

    func typeText(_ text: String) throws {
        try check()
        calls.append("type \(text)")
    }

    func swipe(fromX: Int, fromY: Int, toX: Int, toY: Int, durationMs: Int) throws {
        try check()
        calls.append("swipe \(fromX) \(fromY) \(toX) \(toY) \(durationMs)")
    }

    func launchApp(bundleID: String, args: [String]) throws {
        try check()
        calls.append("launch \(bundleID) \(args)")
        foreground = bundleID
    }

    func terminateApp(bundleID: String) throws -> Bool {
        try check()
        calls.append("terminate \(bundleID)")
        return bundleID == foreground
    }

    func alerts() throws -> [AlertInfo] { alertList }

    func handleAlert(_ action: AlertAction, button: String?) throws -> Bool {
        guard let alert = alertList.first else { return false }
        if let button, !alert.buttons.contains(button) { throw GuestError.failed("no button \(button)") }
        let pressed = button ?? (action == .accept ? alert.buttons.last! : alert.buttons.first!)
        calls.append("alert \(action.rawValue) \(pressed)")
        alertList.removeFirst()
        return true
    }
}

/// DeviceLab's side, faked from guest-protocol.md: sends requests through the HTTP transport (parser, router,
/// dispatcher) as raw bytes, the way the XCUITest server feeds them, with the token as a bearer header on every
/// request, and decodes the answers.
final class FakeHost {
    let dispatcher: Dispatcher
    var parser = HTTPRequestParser()
    let router: RPCHTTPRouter
    var bearer: String? = FakeHost.token
    private var nextID = 1

    init(dispatcher: Dispatcher) {
        self.dispatcher = dispatcher
        router = RPCHTTPRouter(tokenMatches: dispatcher.tokenMatches)
    }

    /// Feeds raw bytes and returns the raw responses, as the server would write them.
    func send(raw: Data) -> [HTTPResponse] {
        parser.feed(raw).map { event in
            switch event {
            case let .reject(r): return r
            case let .request(req):
                switch router.route(req) {
                case let .respond(r): return r
                case let .dispatch(parsed):
                    let session = Session(preauthenticated: true)
                    return router.response(dispatcher.handle(parsed: parsed, session: session), for: req)
                }
            }
        }
    }

    static func post(_ body: Data, path: String = "/rpc", bearer: String? = FakeHost.token, extra: String = "") -> Data {
        var s = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1:8100\r\nContent-Type: application/json\r\n"
        if let bearer { s += "Authorization: Bearer \(bearer)\r\n" }
        s += "Content-Length: \(body.count)\r\n\(extra)\r\n"
        var d = Data(s.utf8)
        d.append(body)
        return d
    }

    /// Calls `method`; returns the HTTP status and the decoded response object.
    func callWithStatus(_ method: String, _ params: JSON = [:]) -> (Int, JSON) {
        let id = nextID
        nextID += 1
        let body: JSON = ["id": .int(id), "method": .string(method), "params": params]
        let responses = send(raw: FakeHost.post(body.encoded(), bearer: bearer))
        precondition(responses.count == 1, "expected one response, got \(responses)")
        let decoded = try! JSON.decode(responses[0].body)
        precondition(decoded["id"] == .int(id), "id mismatch in \(decoded)")
        return (responses[0].status, decoded)
    }

    /// Calls `method` and returns the decoded response object; the HTTP status must be 200.
    @discardableResult
    func call(_ method: String, _ params: JSON = [:]) -> JSON {
        let (status, decoded) = callWithStatus(method, params)
        precondition(status == 200, "HTTP \(status): \(decoded)")
        return decoded
    }

    @discardableResult
    func hello(token: String = FakeHost.token) -> JSON {
        call("hello", ["protocol": .string(guestProtocolVersion), "token": .string(token)])
    }

    static let token = "0123456789abcdef-token-ABCDEF"
}

func makeHost(driver: FakeDriver = FakeDriver()) -> (FakeHost, FakeDriver) {
    let config = RunnerConfig(token: FakeHost.token, port: 8100)
    let identity = GuestIdentity(name: "devicelab-ios-runner", version: "0.1.0", osVersion: "18.2")
    return (FakeHost(dispatcher: makeRunnerDispatcher(config: config, identity: identity, driver: driver)), driver)
}

extension JSON {
    var errorCode: String? { self["error"]?["code"]?.stringValue }
    var result: JSON? { self["result"] }
}
