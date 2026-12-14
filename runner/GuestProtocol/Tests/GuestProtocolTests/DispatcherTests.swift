import Foundation
import XCTest
@testable import GuestProtocol

final class DispatcherTests: XCTestCase {
    func testHelloReportsIdentityAndOnlyImplementedCapabilities() {
        let driver = FakeDriver()
        driver.capabilities = [.uiTree, .tap]
        let (host, _) = makeHost(driver: driver)
        let r = host.hello().result
        XCTAssertEqual(r?["protocol"], "devicelab-guest/1")
        XCTAssertEqual(r?["guest"], ["name": "devicelab-ios-runner", "version": "0.1.0"])
        XCTAssertEqual(r?["os"], ["family": "ios", "version": "18.2"])
        XCTAssertEqual(r?["capabilities"], ["health", "hello", "tap", "ui_tree"])
        // A method /1 defines that the driver does not implement is unsupported, not unknown.
        XCTAssertEqual(host.call("swipe", ["x1": 1, "y1": 1, "x2": 2, "y2": 2]).errorCode, "unsupported")
        XCTAssertEqual(host.call("exec", ["argv": ["true"]]).errorCode, "unsupported")
    }

    func testAllCapabilitiesAdvertisedWhenImplemented() {
        let (host, _) = makeHost()
        XCTAssertEqual(
            host.hello().result?["capabilities"],
            ["alerts", "health", "hello", "launch_app", "swipe", "tap", "terminate_app", "type_text", "ui_tree"])
    }

    func testEveryHTTPRequestNeedsTheBearerToken() {
        let (host, driver) = makeHost()
        for bearer in [nil, "wrong-token-wrong-token-wrong"] as [String?] {
            host.bearer = bearer
            for method in ["hello", "health", "tap", "nope"] {
                let (status, r) = host.callWithStatus(method, ["x": 10, "y": 10])
                XCTAssertEqual(status, 401, method)
                XCTAssertEqual(r.errorCode, "unauthorized", method)
            }
        }
        XCTAssertTrue(driver.calls.isEmpty)
        host.bearer = FakeHost.token
        // Over HTTP the header authenticates each request; hello is how the host learns the capabilities.
        XCTAssertEqual(host.call("health").result?["ok"], true)
        XCTAssertNotNil(host.hello().result)
        XCTAssertNotNil(host.hello().result, "over HTTP each hello answers with the current set")
        // The header is the only authentication over HTTP: hello's token parameter is ignored.
        XCTAssertNotNil(host.hello(token: "wrong-token-wrong-token-wrong").result)
        XCTAssertNotNil(host.call("hello", ["protocol": "devicelab-guest/1"]).result)
    }

    func testStreamSessionsNeedHelloFirstAndOnlyOnce() {
        let (host, _) = makeHost()
        let d = host.dispatcher
        let session = Session()
        func call(_ method: String, _ params: [String: JSON] = [:]) -> JSON {
            d.handle(RPCRequest(id: 1, method: method, params: params), session: session)
        }
        let hello: [String: JSON] = ["protocol": "devicelab-guest/1", "token": .string(FakeHost.token)]
        XCTAssertEqual(call("health").errorCode, "unauthorized")
        XCTAssertEqual(call("hello", ["protocol": "devicelab-guest/1", "token": "nope"]).errorCode, "unauthorized")
        XCTAssertEqual(call("health").errorCode, "unauthorized")
        XCTAssertNotNil(call("hello", hello).result)
        XCTAssertEqual(call("health").result?["ok"], true)
        XCTAssertEqual(call("hello", hello).errorCode, "bad_params")
        XCTAssertEqual(call("health").result?["ok"], true, "still authenticated after a second hello")
    }

    func testStreamHelloChecksTheTokenBeforeTheProtocol() {
        let (host, _) = makeHost()
        let r = host.dispatcher.handle(
            RPCRequest(id: 1, method: "hello", params: ["protocol": "devicelab-guest/99", "token": "nope"]),
            session: Session())
        XCTAssertEqual(r.errorCode, "unauthorized")
    }

    func testHelloChecksTheProtocol() {
        let (host, _) = makeHost()
        XCTAssertEqual(host.call("hello", ["token": .string(FakeHost.token)]).errorCode, "bad_params")
        XCTAssertEqual(
            host.call("hello", ["protocol": "devicelab-guest/2", "token": .string(FakeHost.token)]).errorCode,
            "unsupported")
    }

    func testUnknownMethod() {
        let (host, _) = makeHost()
        host.hello()
        let r = host.call("reboot")
        XCTAssertEqual(r.errorCode, "unknown_method")
        XCTAssertEqual(r["error"]?["message"], "unknown method reboot")
    }

    func testMalformedRequests() {
        let (host, _) = makeHost()
        let d = host.dispatcher
        func answer(_ s: String) -> JSON {
            try! JSON.decode(d.handle(body: Data(s.utf8), session: Session(preauthenticated: true)))
        }
        XCTAssertEqual(answer("not json"), ["id": nil, "error": ["code": "bad_params", "message": "the body is not a JSON object"]])
        XCTAssertEqual(answer("[1]").errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"method": "hello"}"#)["id"], .null)
        XCTAssertEqual(answer(#"{"id": "1", "method": "hello"}"#).errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"id": true, "method": "hello"}"#).errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"id": 7}"#), ["id": 7, "error": ["code": "unknown_method", "message": "the request has no method name"]])
        XCTAssertEqual(answer(#"{"id": 7, "method": ""}"#).errorCode, "unknown_method")
        XCTAssertEqual(answer(#"{"id": 7, "params": []}"#).errorCode, "unknown_method", "method before params")
        XCTAssertEqual(answer(#"{"id": 8, "method": "health", "params": null}"#).errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"id": 8, "method": "hello", "params": []}"#).errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"id": 9, "method": "health"}"#)["id"], 9)
    }

    func testDriverErrorsBecomeProtocolErrors() {
        let (host, driver) = makeHost()
        host.hello()
        driver.failNext = GuestError.unsupported("not on this OS")
        XCTAssertEqual(host.call("tap", ["x": 1, "y": 1]).errorCode, "unsupported")
        struct Boom: Error {}
        driver.failNext = Boom()
        XCTAssertEqual(host.call("tap", ["x": 1, "y": 1]).errorCode, "failed")
    }

    func testCapabilityNamesAreMethodNames() {
        let registry = MethodRegistry()
        registry.register("ui_tree") { _ in [:] }
        registry.register("health") { _ in [:] }
        XCTAssertEqual(registry.capabilities, ["health", "hello", "ui_tree"])
    }

    func testConstantTimeEqual() {
        XCTAssertTrue(constantTimeEqual(Array("abc".utf8), Array("abc".utf8)))
        XCTAssertFalse(constantTimeEqual(Array("abc".utf8), Array("abd".utf8)))
        XCTAssertFalse(constantTimeEqual(Array("abc".utf8), Array("abcd".utf8)))
        XCTAssertFalse(constantTimeEqual([], Array("a".utf8)))
    }

    func testConfigFromEnvironment() {
        let ok = RunnerConfig.from(environment: [
            "DEVICELAB_RUNNER_TOKEN": FakeHost.token, "DEVICELAB_RUNNER_PORT": "8100",
        ])
        XCTAssertEqual(try? ok.get(), RunnerConfig(token: FakeHost.token, port: 8100, timeoutMs: 30000))
        let cases: [[String: String]] = [
            [:],
            ["DEVICELAB_RUNNER_TOKEN": "short", "DEVICELAB_RUNNER_PORT": "8100"],
            ["DEVICELAB_RUNNER_TOKEN": FakeHost.token],
            ["DEVICELAB_RUNNER_TOKEN": FakeHost.token, "DEVICELAB_RUNNER_PORT": "80"],
            ["DEVICELAB_RUNNER_TOKEN": FakeHost.token, "DEVICELAB_RUNNER_PORT": "70000"],
            ["DEVICELAB_RUNNER_TOKEN": FakeHost.token, "DEVICELAB_RUNNER_PORT": "8100",
             "DEVICELAB_RUNNER_TIMEOUT_MS": "5"],
        ]
        for env in cases {
            if case .success = RunnerConfig.from(environment: env) { XCTFail("accepted \(env)") }
        }
        let t = RunnerConfig.from(environment: [
            "DEVICELAB_RUNNER_TOKEN": FakeHost.token, "DEVICELAB_RUNNER_PORT": "8100",
            "DEVICELAB_RUNNER_TIMEOUT_MS": "5000",
        ])
        XCTAssertEqual(try? t.get().timeoutMs, 5000)
    }
}
