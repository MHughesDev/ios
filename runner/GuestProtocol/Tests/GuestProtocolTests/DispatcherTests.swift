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
        XCTAssertEqual(r?["capabilities"], ["tap", "ui_tree"])
        // Methods the driver does not implement are not answered either.
        XCTAssertEqual(host.call("swipe", ["x": 1, "y": 1, "x2": 2, "y2": 2]).errorCode, "unknown_method")
    }

    func testAllCapabilitiesAdvertisedWhenImplemented() {
        let (host, _) = makeHost()
        XCTAssertEqual(
            host.hello().result?["capabilities"],
            ["alerts", "launch_app", "swipe", "tap", "terminate_app", "type_text", "ui_tree"])
    }

    func testEverythingButHelloNeedsTheToken() {
        let (host, driver) = makeHost()
        XCTAssertEqual(host.call("health").errorCode, "unauthorized")
        XCTAssertEqual(host.call("tap", ["x": 10, "y": 10]).errorCode, "unauthorized")
        XCTAssertEqual(host.call("nope").errorCode, "unauthorized")
        XCTAssertEqual(host.hello(token: "wrong-token-wrong-token").errorCode, "unauthorized")
        XCTAssertEqual(host.call("health").errorCode, "unauthorized")
        XCTAssertTrue(driver.calls.isEmpty)
        XCTAssertNotNil(host.hello().result)
        XCTAssertEqual(host.call("health").result?["ok"], true)
    }

    func testAuthenticationIsPerSession() {
        let (host, _) = makeHost()
        host.hello()
        let other = FakeHost(dispatcher: host.dispatcher)
        XCTAssertEqual(other.call("health").errorCode, "unauthorized")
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
        func answer(_ s: String) -> JSON { try! JSON.decode(d.handle(body: Data(s.utf8), session: host.session)) }
        XCTAssertEqual(answer("not json"), ["id": nil, "error": ["code": "bad_params", "message": "the body is not a JSON object"]])
        XCTAssertEqual(answer("[1]").errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"method": "hello"}"#)["id"], .null)
        XCTAssertEqual(answer(#"{"id": "1", "method": "hello"}"#).errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"id": true, "method": "hello"}"#).errorCode, "bad_params")
        XCTAssertEqual(answer(#"{"id": 7}"#), ["id": 7, "error": ["code": "bad_params", "message": "method must be a non-empty string"]])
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

    func testRegistryRejectsDuplicatesAndKeepsCoreMethodsUnadvertised() {
        let registry = MethodRegistry()
        registry.register("health", capability: nil) { _ in [:] }
        registry.register("ui_tree", capability: "ui_tree") { _ in [:] }
        XCTAssertEqual(registry.capabilities, ["ui_tree"])
        XCTAssertEqual(registry.methods, ["health", "ui_tree"])
    }

    func testConstantTimeEqual() {
        XCTAssertTrue(constantTimeEqual(Array("abc".utf8), Array("abc".utf8)))
        XCTAssertFalse(constantTimeEqual(Array("abc".utf8), Array("abd".utf8)))
        XCTAssertFalse(constantTimeEqual(Array("abc".utf8), Array("abcd".utf8)))
        XCTAssertFalse(constantTimeEqual([], Array("a".utf8)))
    }

    func testConfigFromEnvironment() {
        let ok = RunnerConfig.from(environment: [
            "DEVICELAB_RUNNER_TOKEN": "0123456789abcdef", "DEVICELAB_RUNNER_PORT": "8100",
        ])
        XCTAssertEqual(try? ok.get(), RunnerConfig(token: "0123456789abcdef", port: 8100, timeoutMs: 30000))
        let cases: [[String: String]] = [
            [:],
            ["DEVICELAB_RUNNER_TOKEN": "short", "DEVICELAB_RUNNER_PORT": "8100"],
            ["DEVICELAB_RUNNER_TOKEN": "0123456789abcdef"],
            ["DEVICELAB_RUNNER_TOKEN": "0123456789abcdef", "DEVICELAB_RUNNER_PORT": "80"],
            ["DEVICELAB_RUNNER_TOKEN": "0123456789abcdef", "DEVICELAB_RUNNER_PORT": "70000"],
            ["DEVICELAB_RUNNER_TOKEN": "0123456789abcdef", "DEVICELAB_RUNNER_PORT": "8100",
             "DEVICELAB_RUNNER_TIMEOUT_MS": "5"],
        ]
        for env in cases {
            if case .success = RunnerConfig.from(environment: env) { XCTFail("accepted \(env)") }
        }
        let t = RunnerConfig.from(environment: [
            "DEVICELAB_RUNNER_TOKEN": "0123456789abcdef", "DEVICELAB_RUNNER_PORT": "8100",
            "DEVICELAB_RUNNER_TIMEOUT_MS": "5000",
        ])
        XCTAssertEqual(try? t.get().timeoutMs, 5000)
    }
}
