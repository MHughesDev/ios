import Foundation
import XCTest
@testable import GuestProtocol

/// Plays DeviceLab's conformance vectors (runner/conformance/v1, pinned by runner/conformance/DEVICELAB_SHA) against
/// the runner's HTTP transport in-process, as the iOS runner profile: the `http` and `both` vectors, each gated on
/// the capabilities the runner advertises. The driver is a fake, so vectors that need a real UI (ui_tree) check the
/// shape the runner builds from the fake's snapshot.
final class ConformanceTests: XCTestCase {
    static let token = "conformance-token-0123456789abcdefXYZ"

    /// A screen with what a real snapshot has: an app window, text, a button, a switch and a filled secure field.
    static func sampleDriver() -> FakeDriver {
        let d = FakeDriver()
        d.foreground = "com.example.DeviceLabConformance"
        d.roots = [
            RawElement(type: "application", label: "Conformance", frame: PointRect(x: 0, y: 0, width: 390, height: 844),
                       children: [
                           RawElement(type: "window", frame: PointRect(x: 0, y: 0, width: 390, height: 844), children: [
                               RawElement(type: "navigationBar", label: "Sign in",
                                          frame: PointRect(x: 0, y: 47, width: 390, height: 44)),
                               RawElement(type: "staticText", label: "Welcome",
                                          frame: PointRect(x: 20, y: 100, width: 200, height: 20)),
                               RawElement(type: "textField", label: "User", value: "ada", placeholder: "Name",
                                          frame: PointRect(x: 20, y: 140, width: 350, height: 40), focused: true),
                               RawElement(type: "secureTextField", label: "Password", value: "••••",
                                          frame: PointRect(x: 20, y: 190, width: 350, height: 40),
                                          children: [RawElement(type: "other", frame: PointRect(x: 20, y: 190, width: 10, height: 10))]),
                               RawElement(type: "switch", label: "Remember me", value: "1",
                                          frame: PointRect(x: 20, y: 240, width: 60, height: 30)),
                               RawElement(type: "button", label: "Sign In", identifier: "signin",
                                          frame: PointRect(x: 20, y: 290, width: 350, height: 44)),
                               RawElement(type: "button", label: "Off screen",
                                          frame: PointRect(x: 500, y: 900, width: 10, height: 10)),
                           ]),
                       ]),
        ]
        return d
    }

    static func guest(driver: FakeDriver = sampleDriver()) -> Conformance.HTTPGuest {
        let identity = GuestIdentity(name: "devicelab-ios-runner", version: "0.1.0", osVersion: "18.2")
        let dispatcher = makeRunnerDispatcher(config: RunnerConfig(token: token, port: 8100), identity: identity,
                                              driver: driver)
        return Conformance.HTTPGuest(token: token, tmp: "/tmp") {
            RPCHTTPConnection(dispatcher: dispatcher, timeoutMs: RunnerConfig.defaultTimeoutMs)
        }
    }

    func testThePinIsAFullSha() throws {
        let sha = try String(contentsOf: Conformance.root.appendingPathComponent("DEVICELAB_SHA"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(sha.range(of: "^[0-9a-f]{40}$", options: .regularExpression), "DEVICELAB_SHA: \(sha)")
    }

    func testTheRunnerPassesEveryHTTPVector() throws {
        let vectors = try Conformance.loadVectors()
        let guest = Self.guest()
        var passed: [String] = []
        var skipped: [String: String] = [:]
        for vector in vectors {
            do {
                switch try Conformance.runHTTP(vector, guest: guest) {
                case .passed: passed.append(vector.name)
                case let .skipped(why): skipped[vector.name] = why
                }
            } catch {
                XCTFail("\(error)")
            }
        }
        let applicable = vectors.filter { $0.transport != "vsock-lines" }
        print("conformance: \(passed.count) of \(applicable.count) http/both vectors played and passed; "
            + "\(applicable.count - passed.count) skipped for capabilities the runner does not list; "
            + "\(vectors.count - applicable.count) vsock-lines vectors are not for this transport")
        for v in applicable where skipped[v.name] != nil {
            // Only capability gates may skip an HTTP vector, and only for methods outside the runner's set.
            XCTAssertTrue(skipped[v.name]!.hasPrefix("needs"), "\(v.name): \(skipped[v.name]!)")
        }
        // The runner's own capabilities' vectors must all have run, not been skipped.
        let caps = Set(RunnerCapability.allCases.map(\.rawValue)).union(["hello", "health"])
        for v in applicable {
            let need = Set((v.data["requires"]?["capabilities"]?.arrayValue ?? []).compactMap(\.stringValue))
            if !need.isEmpty, need.isSubset(of: caps) {
                XCTAssertTrue(passed.contains(v.name), "\(v.name) needs only runner capabilities but did not run")
            }
        }
        XCTAssertGreaterThan(passed.count, 0)
    }

    func testEmptyRawBodiesAreSentAsZeroBytes() throws {
        // http-empty-body-*: one empty text segment, expect_size 0, and nothing but the head over HTTP.
        let vectors = try Conformance.loadVectors()
        let names = ["http-empty-body-missing-authorization", "http-empty-body-wrong-bearer"]
        for name in names {
            let v = try XCTUnwrap(vectors.first { $0.name == name }, name)
            let send = try XCTUnwrap(v.data["steps"]?.arrayValue?.first?["send"], name)
            let body = try Conformance.encode(send)
            XCTAssertEqual(body.count, 0, name)
            let wire = try Conformance.httpRequest(body: body, auth: send["auth"], token: Self.token)
            let text = String(decoding: wire, as: UTF8.self)
            XCTAssertTrue(text.hasSuffix("Content-Length: 0\r\n\r\n"), name)
            XCTAssertEqual(try Conformance.runHTTP(v, guest: Self.guest()), .passed, name)
        }
    }

    func testCapabilityGatesFollowWhatHelloLists() throws {
        // With a driver that serves fewer methods, their vectors are skipped and the capabilities-absent vectors for
        // them run (and pass: a defined method that is not listed is unsupported).
        let driver = Self.sampleDriver()
        driver.capabilities = [.uiTree]
        let guest = Self.guest(driver: driver)
        let vectors = try Conformance.loadVectors()
        let absentTap = try XCTUnwrap(vectors.first { $0.name == "absent-tap" })
        XCTAssertEqual(try Conformance.runHTTP(absentTap, guest: guest), .passed)
        let tapMissing = try XCTUnwrap(vectors.first { $0.name == "tap-x-missing" })
        guard case .skipped = try Conformance.runHTTP(tapMissing, guest: guest) else {
            return XCTFail("tap-x-missing should be skipped without tap")
        }
    }

    // MARK: the runner's own rules, so a broken matcher cannot pass everything

    func testMatchersRejectWhatTheyShould() {
        let dir = Conformance.root.appendingPathComponent("v1")
        func m(_ matcher: JSON, _ actual: JSON?) -> Bool { Conformance.match(matcher, actual, versionDir: dir) == nil }
        XCTAssertTrue(m(["id": 1, "result": ["ok": true]], ["id": 1, "result": ["ok": true, "extra": 2]]))
        XCTAssertFalse(m(["id": 1], ["id": 2]))
        XCTAssertFalse(m(1, true), "JSON types are kept apart")
        XCTAssertFalse(m(true, 1))
        XCTAssertTrue(m(1, .double(1.0)))
        XCTAssertFalse(m(["id": nil], [:]), "a null matcher needs the key present")
        XCTAssertTrue(m(["id": nil], ["id": nil]))
        XCTAssertTrue(m(["k": ["$absent": true]], [:]))
        XCTAssertFalse(m(["k": ["$absent": true]], ["k": nil]))
        XCTAssertFalse(m(["$type": "integer"], .double(1.5)))
        XCTAssertFalse(m(["$type": "integer"], true))
        XCTAssertTrue(m(["$type": ["string", "null"]], .null))
        XCTAssertFalse(m(["$excludes_text": "secret"], "has secret inside"))
        XCTAssertFalse(m(["$base64_len": ["min": 3, "max": 3]], "AAA="))
        XCTAssertTrue(m(["$base64_len": ["min": 2, "max": 2]], "AAA="))
        XCTAssertFalse(m(["$len": ["max": 1]], [1, 2]))
        XCTAssertFalse(m(["$one_of": ["a", "b"]], "c"))
        XCTAssertFalse(m(["$eq": ["a": 1]], ["a": 1, "b": 2]))
        XCTAssertFalse(m(["$not": ["$any": true]], 1))
        XCTAssertFalse(m(["$each": ["$type": "string"]], ["a", 1]))
        XCTAssertFalse(m(["$any_of": [["$absent": true], ["$type": "string"]]], JSON.int(1)))
        XCTAssertFalse(m(["$frobnicate": 1], 1), "an unknown operator fails")
    }

    func testTheUITreeSchemaAndRefsCheckRejectBadTrees() throws {
        let dir = Conformance.root.appendingPathComponent("v1")
        let good: JSON = [
            "root": "r", "screen": ["w": 10, "h": 10],
            "nodes": [["id": "r", "role": "screen", "name": "", "value": nil, "bounds": [0, 0, 10, 10],
                       "focused": false, "enabled": true, "secure": false, "children": []]],
        ]
        let matcher: JSON = ["$all_of": [["$schema": "schemas/ui_tree.schema.json"], ["$check": "ui_tree_refs"]]]
        XCTAssertNil(Conformance.match(matcher, good, versionDir: dir))
        func with(_ edit: (inout [String: JSON]) -> Void) -> JSON {
            var node = good["nodes"]!.arrayValue![0].objectValue!
            edit(&node)
            var tree = good.objectValue!
            tree["nodes"] = [.object(node)]
            return .object(tree)
        }
        let bad: [(String, JSON)] = [
            ("upper-case role", with { $0["role"] = "Button" }),
            ("value missing", with { $0.removeValue(forKey: "value") }),
            ("three bounds", with { $0["bounds"] = [0, 0, 1] }),
            ("secure with a value", with { $0["secure"] = true; $0["value"] = "pw" }),
            ("secure with children", with { $0["secure"] = true; $0["children"] = ["r"] }),
            ("unknown child", with { $0["children"] = ["nope"] }),
            ("checked not bool", with { $0["checked"] = "yes" }),
        ]
        for (label, tree) in bad {
            XCTAssertNotNil(Conformance.match(matcher, tree, versionDir: dir), label)
        }
    }

    func testEveryResponseChecks() {
        func rejects(_ s: String) -> Bool {
            (try? Conformance.checkResponse(Data(s.utf8), token: Self.token)) == nil
        }
        XCTAssertFalse(rejects(#"{"id":1,"result":{}}"#))
        XCTAssertTrue(rejects(#"{"id":1,"result":{},"error":{"code":"x","message":"y"}}"#))
        XCTAssertTrue(rejects(#"{"id":null,"result":{}}"#))
        XCTAssertTrue(rejects(#"{"id":"1","result":{}}"#))
        XCTAssertTrue(rejects(#"{"id":1,"error":{"code":"x"}}"#))
        XCTAssertTrue(rejects(#"{"id":1,"result":{"t":"\#(Self.token)"}}"#), "the token never appears")
    }
}
