import Foundation
import XCTest
@testable import GuestProtocol

final class HTTPTests: XCTestCase {
    private func request(_ events: [HTTPRequestParser.Event]) -> HTTPRequest? {
        guard events.count == 1, case let .request(r) = events[0] else { return nil }
        return r
    }

    private func rejectStatus(_ events: [HTTPRequestParser.Event]) -> Int? {
        guard events.count == 1, case let .reject(r) = events[0] else { return nil }
        return r.status
    }

    func testParsesARequestDeliveredInPieces() {
        var p = HTTPRequestParser()
        let raw = FakeHost.post(Data(#"{"id":1,"method":"health"}"#.utf8))
        var events: [HTTPRequestParser.Event] = []
        for byte in raw { events += p.feed(Data([byte])) }
        let r = request(events)
        XCTAssertEqual(r?.method, "POST")
        XCTAssertEqual(r?.path, "/rpc")
        XCTAssertEqual(r?.headers["content-type"], "application/json")
        XCTAssertEqual(r.map { String(decoding: $0.body, as: UTF8.self) }, #"{"id":1,"method":"health"}"#)
        XCTAssertEqual(r?.keepAlive, true)
    }

    func testPipelinedRequestsComeOutInOrder() {
        var p = HTTPRequestParser()
        var raw = FakeHost.post(Data("{\"a\":1}".utf8))
        raw.append(FakeHost.post(Data("{\"b\":2}".utf8), extra: "Connection: close\r\n"))
        let events = p.feed(raw)
        XCTAssertEqual(events.count, 2)
        guard case let .request(a) = events[0], case let .request(b) = events[1] else { return XCTFail() }
        XCTAssertEqual(a.body, Data("{\"a\":1}".utf8))
        XCTAssertEqual(b.body, Data("{\"b\":2}".utf8))
        XCTAssertFalse(b.keepAlive)
    }

    func testRejectsBadFraming() {
        func status(_ s: String, maxBody: Int = 1024) -> Int? {
            var p = HTTPRequestParser(maxHeaderBytes: 256, maxBodyBytes: maxBody)
            return rejectStatus(p.feed(Data(s.utf8)))
        }
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\n\r\n"), 411)
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"), 501)
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\nContent-Length: x\r\n\r\n"), 400)
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n"), 400)
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\nContent-Length: 2048\r\n\r\n"), 413)
        XCTAssertEqual(status("POST /rpc HTTP/2\r\nContent-Length: 0\r\n\r\n"), 505)
        XCTAssertEqual(status("garbage\r\n\r\n"), 400)
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\nno colon\r\n\r\n"), 400)
        XCTAssertEqual(status("POST /rpc HTTP/1.1\r\nX: " + String(repeating: "a", count: 400)), 431)
    }

    func testParserStopsAfterAReject() {
        var p = HTTPRequestParser()
        XCTAssertEqual(rejectStatus(p.feed(Data("garbage\r\n\r\n".utf8))), 400)
        XCTAssertTrue(p.feed(FakeHost.post(Data("{}".utf8))).isEmpty)
    }

    func testRouterRefusesOtherPathsMethodsAndWebPages() {
        let (host, _) = makeHost()
        XCTAssertEqual(host.send(raw: FakeHost.post(Data("{}".utf8), path: "/")).first?.status, 404)
        XCTAssertEqual(host.send(raw: Data("GET /rpc HTTP/1.1\r\n\r\n".utf8)).first?.status, 405)
        XCTAssertEqual(
            host.send(raw: FakeHost.post(Data("{}".utf8), extra: "Origin: http://evil.example\r\n")).first?.status,
            403)
    }

    func testMissingOrWrongBearerIs401WithAnUnauthorizedBody() {
        let (host, _) = makeHost()
        let body = Data(#"{"id":5,"method":"health","params":{}}"#.utf8)
        for raw in [FakeHost.post(body, bearer: nil), FakeHost.post(body, bearer: "x"),
                    FakeHost.post(body, bearer: nil, extra: "Authorization: Basic \(FakeHost.token)\r\n")] {
            let r = host.send(raw: raw)
            XCTAssertEqual(r.first?.status, 401)
            XCTAssertEqual(try JSON.decode(r.first!.body),
                           ["id": 5, "error": ["code": "unauthorized",
                                               "message": "missing or wrong Authorization: Bearer token"]])
        }
        XCTAssertEqual(host.send(raw: FakeHost.post(body)).first?.status, 200)
    }

    func testProtocolErrorsAreHTTP200() {
        let (host, _) = makeHost()
        let r = host.send(raw: FakeHost.post(Data("nope".utf8)))
        XCTAssertEqual(r.first?.status, 200)
        XCTAssertEqual(try JSON.decode(r.first!.body).errorCode, "bad_params")
    }

    // Over HTTP the bearer is checked before the body is parsed (guest-protocol.md, "iOS: HTTP on loopback").

    func testUnreadableBodyWithoutBearerIs401() {
        let (host, _) = makeHost()
        let r = host.send(raw: FakeHost.post(Data("{not json".utf8), bearer: nil))
        XCTAssertEqual(r.first?.status, 401)
        XCTAssertEqual(try JSON.decode(r.first!.body),
                       ["id": nil, "error": ["code": "unauthorized",
                                             "message": "missing or wrong Authorization: Bearer token"]])
    }

    func testUnreadableBodyWithWrongBearerIs401() {
        let (host, _) = makeHost()
        let r = host.send(raw: FakeHost.post(Data("{not json".utf8), bearer: "not-the-token-0123456789"))
        XCTAssertEqual(r.first?.status, 401)
        let body = String(decoding: r.first!.body, as: UTF8.self)
        XCTAssertFalse(body.contains("not-the-token-0123456789"))
        XCTAssertEqual(try JSON.decode(r.first!.body),
                       ["id": nil, "error": ["code": "unauthorized",
                                             "message": "missing or wrong Authorization: Bearer token"]])
    }

    func testUnreadableBodyWithValidBearerIsBadParamsWithNullID() {
        let (host, _) = makeHost()
        let r = host.send(raw: FakeHost.post(Data("{not json".utf8)))
        XCTAssertEqual(r.first?.status, 200)
        XCTAssertEqual(try JSON.decode(r.first!.body),
                       ["id": nil, "error": ["code": "bad_params", "message": "the body is not a JSON object"]])
    }

    func testMalformedEnvelopeWithoutBearerIs401NotItsEnvelopeError() {
        let (host, _) = makeHost()
        // A missing method would be unknown_method and params: null bad_params, but only once authenticated.
        for body in [#"{"id":3}"#, #"{"id":3,"method":"health","params":null}"#] {
            let r = host.send(raw: FakeHost.post(Data(body.utf8), bearer: nil))
            XCTAssertEqual(r.first?.status, 401, body)
            XCTAssertEqual(try JSON.decode(r.first!.body).errorCode, "unauthorized", body)
        }
    }

    func testResponseSerialization() {
        let r = HTTPResponse(status: 200, body: Data("{}".utf8))
        XCTAssertEqual(
            String(decoding: r.serialized(), as: UTF8.self),
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n"
                + "Cache-Control: no-store\r\nConnection: keep-alive\r\n\r\n{}")
    }

    func testTimeoutResponseCarriesTheRequestID() {
        let router = RPCHTTPRouter(tokenMatches: { $0 == "t" })
        let req = HTTPRequest(method: "POST", path: "/rpc", headers: ["authorization": "Bearer t"],
                              body: Data(#"{"id":42,"method":"ui_tree"}"#.utf8))
        guard case let .dispatch(parsed) = router.route(req) else { return XCTFail() }
        let resp = router.timeoutResponse(parsed, after: 30000, for: req)
        XCTAssertEqual(
            try JSON.decode(resp.body),
            ["id": 42, "error": ["code": "timeout", "message": "no answer within 30000 ms"]])
    }
}
