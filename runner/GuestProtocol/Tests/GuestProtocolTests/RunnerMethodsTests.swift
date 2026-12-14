import Foundation
import XCTest
@testable import GuestProtocol

final class RunnerMethodsTests: XCTestCase {
    private func app() -> RawElement {
        let full = PointRect(x: 0, y: 0, width: 390, height: 844)
        return RawElement(
            type: "application", label: "Settings", identifier: "com.apple.Preferences", frame: full,
            children: [
                RawElement(type: "navigationBar", label: "", identifier: "Settings",
                           frame: PointRect(x: 0, y: 47, width: 390, height: 96)),
                RawElement(type: "button", label: "Wi-Fi", frame: PointRect(x: 16, y: 200, width: 358, height: 44)),
                RawElement(type: "switch", label: "Airplane Mode", value: "1",
                           frame: PointRect(x: 300, y: 150, width: 51, height: 31)),
                RawElement(type: "textField", label: "", value: "Search", placeholder: "Search",
                           frame: PointRect(x: 16, y: 100, width: 358, height: 36), focused: true),
                RawElement(type: "secureTextField", label: "Password", value: "••••",
                           frame: PointRect(x: 16, y: 300, width: 358, height: 36),
                           children: [RawElement(type: "staticText", label: "secret",
                                                 frame: PointRect(x: 16, y: 300, width: 50, height: 36))]),
                RawElement(type: "cell", label: "Off screen", frame: PointRect(x: 0, y: 900, width: 390, height: 44)),
                RawElement(type: "weirdThing", label: "Disabled", frame: PointRect(x: 10, y: 400, width: 10, height: 10),
                           enabled: false, selected: true),
            ])
    }

    func testUITreeShapeBoundsAndSecureFields() {
        let driver = FakeDriver()
        driver.roots = [app()]
        let (host, _) = makeHost(driver: driver)
        guard let tree = host.call("ui_tree").result else { return XCTFail("no tree") }
        XCTAssertEqual(tree["root"], "root")
        XCTAssertEqual(tree["screen"], ["w": 1170, "h": 2532])
        XCTAssertEqual(tree["scale"], 3)
        XCTAssertEqual(tree["app"], "com.apple.springboard")
        XCTAssertEqual(tree["title"], "Settings")
        let nodes = tree["nodes"]!.arrayValue!
        func node(_ name: String) -> JSON? { nodes.first { $0["name"]?.stringValue == name } }
        XCTAssertEqual(nodes[0], [
            "id": "root", "role": "screen", "name": "", "value": nil, "bounds": [0, 0, 1170, 2532],
            "focused": false, "enabled": true, "secure": false, "children": ["n0"],
        ])
        XCTAssertEqual(node("Wi-Fi"), [
            "id": "n2", "role": "button", "name": "Wi-Fi", "value": nil, "bounds": [48, 600, 1074, 132],
            "focused": false, "enabled": true, "secure": false, "children": [],
        ])
        XCTAssertEqual(node("Airplane Mode")?["checked"], true)
        XCTAssertEqual(node("Airplane Mode")?["role"], "switch")
        // The placeholder names the field and is not reported as its value.
        XCTAssertEqual(node("Search")?["value"], .null)
        XCTAssertEqual(node("Search")?["focused"], true)
        XCTAssertEqual(node("Search")?["role"], "textbox")
        let pw = node("Password")!
        XCTAssertEqual(pw["secure"], true)
        XCTAssertEqual(pw["value"], .null)
        XCTAssertEqual(pw["filled"], true)
        XCTAssertEqual(pw["children"], [])
        XCTAssertNil(node("secret"), "a secure field's subtree is not read")
        XCTAssertNil(node("Off screen"))
        XCTAssertEqual(node("Disabled")?["role"], "weirdthing", "no unified word: the type name in lower case")
        XCTAssertEqual(node("Disabled")?["enabled"], false)
        XCTAssertEqual(node("Disabled")?["selected"], true)
        XCTAssertEqual(nodes.first { $0["role"] == "application" }?["identifier"], "com.apple.Preferences")
    }

    func testUITreeNodeCap() {
        let driver = FakeDriver()
        driver.roots = [app()]
        let (host, _) = makeHost(driver: driver)
        let tree = host.call("ui_tree", ["max_nodes": 3]).result!
        XCTAssertEqual(tree["nodes"]?.arrayValue?.count, 3)
        XCTAssertEqual(tree["truncated"], "nodes")
        XCTAssertEqual(driver.calls, ["snapshot -"])
        XCTAssertEqual(host.call("ui_tree", ["max_nodes": 0]).errorCode, "bad_params")
        XCTAssertEqual(host.call("ui_tree", ["max_nodes": "ten"]).errorCode, "bad_params")
    }

    func testUITreeForANamedApp() {
        let driver = FakeDriver()
        driver.roots = [app()]
        let (host, _) = makeHost(driver: driver)
        let tree = host.call("ui_tree", ["bundle_id": "com.apple.Preferences"]).result!
        XCTAssertEqual(tree["app"], "com.apple.Preferences")
        XCTAssertEqual(host.call("ui_tree", [:]).result?["app"], "com.apple.springboard", "absent: the foreground app")
        XCTAssertEqual(host.call("ui_tree", ["bundle_id": nil]).result?["app"], "com.apple.springboard",
                       "null: as if absent")
        for bad: JSON in ["rm -rf /", "", 7] {
            XCTAssertEqual(host.call("ui_tree", ["bundle_id": bad]).errorCode, "bad_params", "\(bad)")
        }
        XCTAssertEqual(driver.calls, ["snapshot com.apple.Preferences", "snapshot -", "snapshot -"])
    }

    func testStaticTextRoleAndOtherIsGroup() {
        let tree = UITreeBuilder.build(
            roots: [RawElement(type: "other", frame: PointRect(x: 0, y: 0, width: 10, height: 10),
                               children: [RawElement(type: "staticText", label: "Hi",
                                                     frame: PointRect(x: 0, y: 0, width: 5, height: 5))])],
            screen: ScreenGeometry(widthPoints: 10, heightPoints: 10, scale: 2), app: nil)
        XCTAssertEqual(tree.nodes.map(\.role), ["screen", "group", "statictext"])
        XCTAssertEqual(tree.nodes[2].bounds, PixelBounds(x: 0, y: 0, w: 10, h: 10))
    }

    func testTap() {
        let (host, driver) = makeHost()
        XCTAssertEqual(host.call("tap", ["x": 100, "y": 200.4]).result, [:])
        XCTAssertEqual(host.call("tap", ["x": 10, "y": 20, "duration_ms": 800, "unknown": true]).result, [:],
                       "unknown params are ignored")
        XCTAssertEqual(host.call("tap", ["x": 5000, "y": 10]).errorCode, "bad_params")
        XCTAssertEqual(host.call("tap", ["x": "1", "y": 10]).errorCode, "bad_params")
        XCTAssertEqual(host.call("tap", ["y": 10]).errorCode, "bad_params")
        XCTAssertEqual(host.call("tap", ["x": 1, "y": 1, "duration_ms": 999_999]).errorCode, "bad_params")
        XCTAssertEqual(driver.calls, ["tap 100 200 0", "tap 10 20 800"])
    }

    func testTypeTextAndSwipe() {
        let (host, driver) = makeHost()
        XCTAssertEqual(host.call("type_text", ["text": "héllo"]).result, [:])
        XCTAssertEqual(host.call("type_text", ["text": ""]).errorCode, "bad_params")
        XCTAssertEqual(host.call("type_text", [:]).errorCode, "bad_params")
        XCTAssertEqual(host.call("swipe", ["x1": 500, "y1": 2000, "x2": 500, "y2": 400]).result, [:])
        XCTAssertEqual(host.call("swipe", ["x1": 1, "y1": 1, "x2": 2, "y2": 2, "duration_ms": 10]).errorCode,
                       "bad_params")
        XCTAssertEqual(host.call("swipe", ["x": 1, "y": 1, "x2": 2, "y2": 2]).errorCode, "bad_params")
        XCTAssertEqual(driver.calls, ["type héllo", "swipe 500 2000 500 400 300"])
    }

    func testLaunchAndTerminate() {
        let (host, driver) = makeHost()
        XCTAssertEqual(host.call("launch_app", ["bundle_id": "com.example.app", "args": ["-a"]]).result, [:])
        XCTAssertEqual(host.call("launch_app", [:]).errorCode, "bad_params")
        XCTAssertEqual(host.call("launch_app", ["bundle_id": "com.example.app", "args": [1]]).errorCode,
                       "bad_params")
        XCTAssertEqual(host.call("launch_app", ["bundle_id": "..bad"]).errorCode, "bad_params")
        XCTAssertEqual(host.call("health").result?["app"], "com.example.app")
        XCTAssertEqual(host.call("terminate_app", ["bundle_id": "com.example.app"]).result, ["terminated": true])
        XCTAssertEqual(host.call("terminate_app", ["bundle_id": "com.example.other"]).result, ["terminated": false])
        XCTAssertEqual(driver.calls.first, #"launch com.example.app ["-a"]"#)
    }

    func testAlerts() {
        let driver = FakeDriver()
        let location = AlertInfo(title: "“Maps” Would Like to Use Your Location", message: "",
                                 buttons: ["Don’t Allow", "Allow"], source: "system")
        driver.alertList = [location, location]
        let (host, _) = makeHost(driver: driver)
        let listed = host.call("alerts", ["action": "list"]).result?["alerts"]?.arrayValue?.first
        XCTAssertEqual(listed?["title"], "“Maps” Would Like to Use Your Location")
        XCTAssertEqual(listed?["message"], "")
        XCTAssertEqual(listed?["buttons"], ["Don’t Allow", "Allow"])
        XCTAssertEqual(host.call("alerts", [:]).errorCode, "bad_params")
        XCTAssertEqual(host.call("alerts", ["action": "explode"]).errorCode, "bad_params")
        XCTAssertEqual(host.call("alerts", ["action": "accept", "button": "Maybe"]).errorCode, "failed")
        XCTAssertEqual(host.call("alerts", ["action": "accept"]).result, ["handled": true])
        XCTAssertEqual(host.call("alerts", ["action": "dismiss", "button": "Allow"]).result, ["handled": true])
        XCTAssertEqual(host.call("alerts", ["action": "dismiss"]).result, ["handled": false])
        XCTAssertEqual(host.call("alerts", ["action": "list"]).result, ["alerts": []])
        XCTAssertEqual(driver.calls, ["alert accept Allow", "alert dismiss Allow"])
    }

    func testHealthUptime() {
        var now = Date(timeIntervalSince1970: 1000)
        let config = RunnerConfig(token: FakeHost.token, port: 8100)
        let d = makeRunnerDispatcher(config: config, identity: GuestIdentity(name: "r", version: "1", osVersion: "18"),
                                     driver: FakeDriver(), clock: { now })
        let host = FakeHost(dispatcher: d)
        now = now.addingTimeInterval(2.5)
        XCTAssertEqual(host.call("health").result, ["ok": true, "uptime_ms": 2500, "app": "com.apple.springboard"])
    }

    func testBundleIDCheck() {
        XCTAssertTrue(Params.isBundleID("com.apple.mobilesafari"))
        XCTAssertTrue(Params.isBundleID("org.example.My-App2"))
        for bad in ["", ".a", "a.", "a..b", "a b", "a/b", String(repeating: "a", count: 256)] {
            XCTAssertFalse(Params.isBundleID(bad), bad)
        }
    }
}
