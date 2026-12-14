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

    func launchApp(bundleID: String, arguments: [String], environment: [String: String]) throws {
        try check()
        calls.append("launch \(bundleID) \(arguments) \(environment.sorted { $0.key < $1.key })")
        foreground = bundleID
    }

    func terminateApp(bundleID: String) throws -> Bool {
        try check()
        calls.append("terminate \(bundleID)")
        return bundleID == foreground
    }

    func alerts() throws -> [AlertInfo] { alertList }

    func handleAlert(_ action: AlertAction, button: String?) throws -> String {
        guard let alert = alertList.first else { throw GuestError.failed("no alert is showing") }
        let pressed = button ?? (action == .accept ? alert.buttons.last! : alert.buttons.first!)
        calls.append("alert \(action.rawValue) \(pressed)")
        alertList.removeFirst()
        return pressed
    }
}

/// DeviceLab's side, faked: sends requests through the HTTP transport (parser, router, dispatcher) as raw bytes,
/// the way the XCUITest server feeds them, and decodes the answers.
final class FakeHost {
    let dispatcher: Dispatcher
    let session = Session()
    var parser = HTTPRequestParser()
    let router = RPCHTTPRouter()
    private var nextID = 1

    init(dispatcher: Dispatcher) { self.dispatcher = dispatcher }

    /// Feeds raw bytes and returns the raw responses, as the server would write them.
    func send(raw: Data) -> [HTTPResponse] {
        parser.feed(raw).map { event in
            switch event {
            case let .reject(r): return r
            case let .request(req):
                switch router.route(req) {
                case let .respond(r): return r
                case let .dispatch(parsed):
                    return router.response(dispatcher.handle(parsed: parsed, session: session), for: req)
                }
            }
        }
    }

    static func post(_ body: Data, path: String = "/rpc", extra: String = "") -> Data {
        var s = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1:8100\r\nContent-Type: application/json\r\n"
        s += "Content-Length: \(body.count)\r\n\(extra)\r\n"
        var d = Data(s.utf8)
        d.append(body)
        return d
    }

    /// Calls `method` and returns the decoded response object.
    @discardableResult
    func call(_ method: String, _ params: JSON = [:]) -> JSON {
        let id = nextID
        nextID += 1
        let body: JSON = ["id": .int(id), "method": .string(method), "params": params]
        let responses = send(raw: FakeHost.post(body.encoded()))
        precondition(responses.count == 1 && responses[0].status == 200, "HTTP error \(responses)")
        let decoded = try! JSON.decode(responses[0].body)
        precondition(decoded["id"] == .int(id), "id mismatch in \(decoded)")
        return decoded
    }

    func hello(token: String = FakeHost.token) -> JSON {
        call("hello", ["protocol": .string(guestProtocolVersion), "token": .string(token)])
    }

    static let token = "0123456789abcdef-token"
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
