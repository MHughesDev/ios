import Foundation
@testable import GuestProtocol

/// A runner for DeviceLab's devicelab-guest conformance vectors (DeviceLab's
/// docs/api/guest-protocol-conformance/README.md), for the iOS runner's profile: the `http` and `both` vectors,
/// played over the HTTP transport in-process. Each vector gets a fresh `RPCHTTPConnection`, the connection code the
/// XCUITest server (RunnerUITests/LoopbackServer.swift) runs, fed the exact bytes DeviceLab would send; the
/// responses are serialized and parsed back as DeviceLab would read them off the socket. The format's rules
/// (generators, matchers, the checks on every response) are the README's; this file only implements them, mirroring
/// DeviceLab's reference runner (apps/api/tests/engines/apple_common/conformance.py).
///
/// The vector files are a pinned copy (runner/conformance/DEVICELAB_SHA, fetched with
/// runner/scripts/fetch-conformance.sh), so the tests need no network.
enum Conformance {
    static let protocolName = "devicelab-guest/1"
    static let format = "devicelab-guest-conformance/1"
    static let preambleID = 0

    /// runner/conformance/, found from this file's path (runner/GuestProtocol/Tests/GuestProtocolTests/).
    static let root: URL = {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { u.deleteLastPathComponent() }
        return u.appendingPathComponent("conformance")
    }()

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    struct Vector {
        let version: String
        let area: String
        let data: JSON
        var name: String { data["name"]?.stringValue ?? "?" }
        var transport: String { data["transport"]?.stringValue ?? "?" }
        var versionDir: URL { Conformance.root.appendingPathComponent(version) }
    }

    static func vectorFiles(_ version: String = "v1") throws -> [URL] {
        let dir = root.appendingPathComponent(version)
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Loads every vector, checking the file-level rules of the format on the way.
    static func loadVectors(_ version: String = "v1") throws -> [Vector] {
        var out: [Vector] = []
        var names = Set<String>()
        let files = try vectorFiles(version)
        guard !files.isEmpty else { throw Failure("no vector files under \(root.path)/\(version)") }
        for f in files {
            let doc = try JSON.decode(Data(contentsOf: f))
            let stem = f.deletingPathExtension().lastPathComponent
            guard doc["format"]?.stringValue == format else { throw Failure("\(stem): format is not \(format)") }
            guard doc["protocol"]?.stringValue == protocolName else { throw Failure("\(stem): not \(protocolName)") }
            guard doc["area"]?.stringValue == stem else { throw Failure("\(stem): area is not the file name") }
            guard let vectors = doc["vectors"]?.arrayValue, !vectors.isEmpty else { throw Failure("\(stem): no vectors") }
            for v in vectors {
                let vec = Vector(version: version, area: stem, data: v)
                guard names.insert(vec.name).inserted else { throw Failure("vector name \(vec.name) repeated") }
                out.append(vec)
            }
        }
        return out
    }

    // MARK: building what is sent

    static func substitute(_ v: JSON, token: String, tmp: String) -> JSON {
        switch v {
        case let .string(s):
            return .string(s.replacingOccurrences(of: "{{token}}", with: token)
                .replacingOccurrences(of: "{{tmp}}", with: tmp))
        case let .array(a): return .array(a.map { substitute($0, token: token, tmp: tmp) })
        case let .object(o): return .object(o.mapValues { substitute($0, token: token, tmp: tmp) })
        default: return v
        }
    }

    /// Replaces the generators ($repeat, $base64) with the values they stand for.
    static func expand(_ v: JSON) -> JSON {
        switch v {
        case let .array(a): return .array(a.map(expand))
        case let .object(o):
            if o.count == 1, let g = o["$repeat"] {
                let text = g["text"]?.stringValue ?? ""
                return .string(String(repeating: text, count: g["count"]?.intValue ?? 0))
            }
            if o.count == 1, let g = o["$base64"] {
                let byte = UInt8(truncatingIfNeeded: g["byte"]?.intValue ?? 0)
                return .string(Data(repeating: byte, count: g["count"]?.intValue ?? 0).base64EncodedString())
            }
            return .object(o.mapValues(expand))
        default: return v
        }
    }

    /// The message's bytes (`send.request` as compact UTF-8 JSON, or the `send.raw` segments).
    static func encode(_ send: JSON) throws -> Data {
        if let request = send["request"] {
            return expand(request).encoded()
        }
        guard let segments = send["raw"]?.arrayValue else { throw Failure("a send with neither request nor raw") }
        var data = Data()
        for seg in segments {
            if let text = seg["text"]?.stringValue {
                data.append(Data(text.utf8))
            } else if let b64 = seg["base64"]?.stringValue {
                guard let d = Data(base64Encoded: b64) else { throw Failure("bad base64 segment \(b64)") }
                data.append(d)
            } else if let rep = seg["repeat"]?.stringValue, let n = seg["count"]?.intValue {
                data.append(Data(String(repeating: rep, count: n).utf8))
            } else {
                throw Failure("unknown raw segment \(seg)")
            }
        }
        if let size = send["expect_size"]?.intValue, data.count != size {
            throw Failure("the vector builds \(data.count) bytes, not its expect_size \(size)")
        }
        return data
    }

    // MARK: matching

    static func isOperator(_ m: JSON) -> (String, JSON)? {
        guard case let .object(o) = m, o.count == 1, let (k, v) = o.first, k.hasPrefix("$") else { return nil }
        return (k, v)
    }

    static func strictEqual(_ a: JSON, _ b: JSON) -> Bool {
        switch (a, b) {
        case let (.bool(x), .bool(y)): return x == y
        case (.bool, _), (_, .bool): return false
        case (.int, _), (.double, _):
            guard let x = a.doubleValue, let y = b.doubleValue else { return false }
            if case let .int(i) = a, case let .int(j) = b { return i == j }
            return x == y
        case let (.array(x), .array(y)):
            return x.count == y.count && zip(x, y).allSatisfy { strictEqual($0, $1) }
        case let (.object(x), .object(y)):
            return Set(x.keys) == Set(y.keys) && x.allSatisfy { k, v in strictEqual(v, y[k]!) }
        default: return a == b
        }
    }

    static func jsonTypes(_ v: JSON) -> Set<String> {
        switch v {
        case .null: return ["null"]
        case .bool: return ["boolean"]
        case .int: return ["integer", "number"]
        case let .double(d): return d.rounded() == d ? ["integer", "number"] : ["number"]
        case .string: return ["string"]
        case .array: return ["array"]
        case .object: return ["object"]
        }
    }

    static func inBounds(_ n: Double, _ b: JSON) -> Bool {
        (b["min"]?.doubleValue ?? n) <= n && n <= (b["max"]?.doubleValue ?? n)
    }

    static func short(_ v: JSON?) -> String {
        guard let v else { return "<missing>" }
        let s = String(decoding: v.encoded(), as: UTF8.self)
        return s.count > 200 ? String(s.prefix(200)) + "…" : s
    }

    /// The `ui_tree_refs` check: node ids are unique strings, root is one of them, every child id names a node.
    static func uiTreeRefs(_ tree: JSON) -> String? {
        guard let nodes = tree["nodes"]?.arrayValue else { return "not a tree with a list of nodes" }
        var ids = Set<String>()
        for n in nodes {
            guard let id = n["id"]?.stringValue, ids.insert(id).inserted else {
                return "node id \(short(n["id"])) is missing or repeated"
            }
        }
        guard let root = tree["root"]?.stringValue, ids.contains(root) else {
            return "root \(short(tree["root"])) is not a node id"
        }
        for n in nodes {
            for c in n["children"]?.arrayValue ?? [] where !(c.stringValue.map(ids.contains) ?? false) {
                return "node \(short(n["id"])) names an unknown child \(short(c))"
            }
        }
        return nil
    }

    /// nil when `actual` (nil: a key that is not there) satisfies matcher `m`, else why not.
    static func match(_ m: JSON, _ actual: JSON?, versionDir: URL, path: String = "$") -> String? {
        if let (op, arg) = isOperator(m) {
            return matchOperator(op, arg, actual, versionDir: versionDir, path: path)
        }
        guard let actual else { return "\(path): missing" }
        switch m {
        case let .object(o):
            guard case let .object(a) = actual else { return "\(path): expected an object, got \(short(actual))" }
            for (k, sub) in o.sorted(by: { $0.key < $1.key }) {
                if let why = match(sub, a[k], versionDir: versionDir, path: "\(path).\(k)") { return why }
            }
            return nil
        case let .array(ms):
            guard case let .array(a) = actual, a.count == ms.count else {
                return "\(path): expected an array of \(ms.count), got \(short(actual))"
            }
            for (i, (sub, x)) in zip(ms, a).enumerated() {
                if let why = match(sub, x, versionDir: versionDir, path: "\(path)[\(i)]") { return why }
            }
            return nil
        default:
            return strictEqual(m, actual) ? nil : "\(path): expected \(short(m)), got \(short(actual))"
        }
    }

    static func matchOperator(_ op: String, _ arg: JSON, _ actual: JSON?, versionDir: URL, path: String) -> String? {
        switch op {
        case "$absent":
            return actual == nil ? nil : "\(path): expected no such key, got \(short(actual))"
        case "$any_of":
            let whys = (arg.arrayValue ?? []).map { match($0, actual, versionDir: versionDir, path: path) }
            return whys.contains { $0 == nil } ? nil : whys.compactMap { $0 }.joined(separator: " / ")
        case "$all_of":
            for sub in arg.arrayValue ?? [] {
                if let why = match(sub, actual, versionDir: versionDir, path: path) { return why }
            }
            return nil
        case "$not":
            return match(arg, actual, versionDir: versionDir, path: path) == nil
                ? "\(path): matched what it must not" : nil
        default: break
        }
        guard let actual else { return "\(path): missing" }
        let fail = "\(path): \(op) \(short(arg)) does not hold for \(short(actual))"
        switch op {
        case "$any":
            return nil
        case "$eq":
            return strictEqual(arg, actual) ? nil : fail
        case "$type":
            let wanted = Set(arg.stringValue.map { [$0] } ?? (arg.arrayValue ?? []).compactMap(\.stringValue))
            return wanted.isDisjoint(with: jsonTypes(actual)) ? fail : nil
        case "$one_of":
            return (arg.arrayValue ?? []).contains { strictEqual($0, actual) } ? nil : fail
        case "$contains", "$not_contains":
            guard let a = actual.arrayValue else { return fail }
            let has = (arg.arrayValue ?? []).map { v in a.contains { strictEqual(v, $0) } }
            return (op == "$contains" ? has.allSatisfy { $0 } : !has.contains(true)) ? nil : fail
        case "$includes_text", "$excludes_text":
            let texts = arg.stringValue.map { [$0] } ?? (arg.arrayValue ?? []).compactMap(\.stringValue)
            guard let s = actual.stringValue else { return fail }
            let has = texts.map { s.contains($0) }
            return (op == "$includes_text" ? has.allSatisfy { $0 } : !has.contains(true)) ? nil : fail
        case "$len":
            let n: Int?
            switch actual {
            case let .string(s): n = s.unicodeScalars.count  // code points, as JSON Schema and Python count
            case let .array(a): n = a.count
            default: n = nil
            }
            return n.map { inBounds(Double($0), arg) } == true ? nil : fail
        case "$base64_len":
            guard let s = actual.stringValue, let d = Data(base64Encoded: s) else { return fail }
            return inBounds(Double(d.count), arg) ? nil : fail
        case "$range":
            guard let n = actual.doubleValue else { return fail }
            return inBounds(n, arg) ? nil : fail
        case "$each":
            guard let a = actual.arrayValue else { return fail }
            for (i, x) in a.enumerated() {
                if let why = match(arg, x, versionDir: versionDir, path: "\(path)[\(i)]") { return why }
            }
            return nil
        case "$schema":
            guard let rel = arg.stringValue else { return fail }
            do {
                let schema = try JSON.decode(Data(contentsOf: versionDir.appendingPathComponent(rel)))
                let errors = SchemaValidator(root: schema).validate(actual)
                return errors.first.map { "\(path): \(rel): \($0)" }
            } catch {
                return "\(path): cannot read \(rel): \(error)"
            }
        case "$check":
            guard arg.stringValue == "ui_tree_refs" else { return "\(path): unknown check \(short(arg))" }
            return uiTreeRefs(actual).map { "\(path): ui_tree_refs: \($0)" }
        default:
            return "\(path): unknown operator \(op)"
        }
    }

    /// The rules every response meets (README, "Every response"). Returns it parsed.
    static func checkResponse(_ body: Data, token: String) throws -> JSON {
        if !token.isEmpty, body.range(of: Data(token.utf8)) != nil {
            throw Failure("a response contains the token")
        }
        guard let resp = try? JSON.decode(body) else {
            throw Failure("a response is not JSON: \(String(decoding: body.prefix(200), as: UTF8.self))")
        }
        guard case let .object(o) = resp, let id = o["id"] else {
            throw Failure("a response is not an object with an id: \(short(resp))")
        }
        switch id {
        case .null, .int: break
        default: throw Failure("a response id is neither an integer nor null: \(short(id))")
        }
        guard (o["result"] != nil) != (o["error"] != nil) else {
            throw Failure("a response has not exactly one of result and error: \(short(resp))")
        }
        if let e = o["error"] {
            guard e["code"]?.stringValue != nil, e["message"]?.stringValue != nil else {
                throw Failure("an error has no string code and message: \(short(e))")
            }
        } else if id == .null {
            throw Failure("a result with id null")
        }
        return resp
    }

    // MARK: the HTTP transport, in-process

    /// A guest under test: makes the connection state for one TCP connection.
    struct HTTPGuest {
        let token: String
        let tmp: String
        let makeConnection: () -> RPCHTTPConnection
    }

    /// One HTTP/1.1 response as read off the wire.
    struct WireResponse {
        let status: Int
        let body: Data
    }

    static func httpRequest(body: Data, auth: JSON?, token: String) throws -> Data {
        var head = "POST /rpc HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
        switch auth {
        case nil, .some(.string("valid")): head += "Authorization: Bearer \(token)\r\n"
        case .some(.string("missing")): break
        case let .some(a):
            guard let h = a["header"]?.stringValue else { throw Failure("bad send.auth \(short(a))") }
            head += "Authorization: \(h)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }

    /// Parses a serialized response (status line, headers, Content-Length body) as a client would.
    static func readWire(_ bytes: Data) throws -> WireResponse {
        guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else { throw Failure("a response with no header end") }
        let head = String(decoding: bytes[bytes.startIndex..<end.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, parts[0] == "HTTP/1.1", let status = Int(parts[1]) else {
            throw Failure("a bad status line: \(lines[0])")
        }
        var length: Int?
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].lowercased() == "content-length" {
                length = Int(kv[1].trimmingCharacters(in: .whitespaces))
            }
        }
        let body = Data(bytes[end.upperBound...])
        guard let length, length == body.count else { throw Failure("Content-Length does not match the body") }
        return WireResponse(status: status, body: body)
    }

    final class HTTPSession {
        let guest: HTTPGuest
        var connection: RPCHTTPConnection

        init(_ guest: HTTPGuest) {
            self.guest = guest
            connection = guest.makeConnection()
        }

        func post(_ send: JSON) throws -> WireResponse {
            let bytes = try httpRequest(body: try encode(send), auth: send["auth"], token: guest.token)
            let responses = connection.feed(bytes) { work in work() }
            guard responses.count == 1 else { throw Failure("\(responses.count) HTTP responses to one request") }
            return try readWire(responses[0].serialized())
        }

        func step(_ step: JSON, versionDir: URL) throws {
            guard let send = step["send"] else { throw Failure("a step with no send") }
            let r = try post(send)
            guard let expects = step["expect"]?.arrayValue, expects.count == 1 else {
                throw Failure("an HTTP step needs exactly one expect entry")
            }
            let want = expects[0]
            let status = want["status"]?.intValue ?? 200
            guard r.status == status else {
                throw Failure("HTTP \(r.status), expected \(status): \(String(decoding: r.body.prefix(300), as: UTF8.self))")
            }
            guard let matcher = want["response"] else { return }  // status only: the body is not specified
            let resp = try checkResponse(r.body, token: guest.token)
            if let why = match(matcher, resp, versionDir: versionDir) {
                throw Failure("response \(short(resp)): \(why)")
            }
        }
    }

    static func helloStep(token: String) -> JSON {
        [
            "send": ["request": ["id": .int(preambleID), "method": "hello",
                                 "params": ["protocol": .string(protocolName), "token": .string(token)]]],
            "expect": [["response": ["id": .int(preambleID), "result": ["capabilities": ["$type": "array"]]]]],
        ]
    }

    /// `hello` on its own request: the capabilities `requires` is checked against (hello and health always count).
    static func probeCapabilities(_ guest: HTTPGuest) throws -> Set<String> {
        let s = HTTPSession(guest)
        let hello = helloStep(token: guest.token)
        let r = try s.post(hello["send"]!)
        let resp = try checkResponse(r.body, token: guest.token)
        if r.status != 200 || match(hello["expect"]!.arrayValue![0]["response"]!, resp, versionDir: root) != nil {
            throw Failure("the probe hello failed: HTTP \(r.status) \(short(resp))")
        }
        let caps = (resp["result"]?["capabilities"]?.arrayValue ?? []).compactMap(\.stringValue)
        return Set(caps).union(["hello", "health"])
    }

    enum Outcome: Equatable {
        case passed
        case skipped(String)
    }

    /// Plays `vector` over HTTP. Throws `Failure`; returns `.skipped` when the vector is not for HTTP or the guest
    /// does not meet its `requires`.
    static func runHTTP(_ vector: Vector, guest: HTTPGuest) throws -> Outcome {
        let v = substitute(vector.data, token: guest.token, tmp: guest.tmp)
        guard vector.transport == "http" || vector.transport == "both" else {
            return .skipped("for \(vector.transport)")
        }
        if let req = v["requires"] {
            let caps = try probeCapabilities(guest)
            let need = Set((req["capabilities"]?.arrayValue ?? []).compactMap(\.stringValue))
            let absent = Set((req["capabilities_absent"]?.arrayValue ?? []).compactMap(\.stringValue))
            let missing = need.subtracting(caps)
            let present = absent.intersection(caps)
            if !missing.isEmpty || !present.isEmpty {
                return .skipped("needs \(missing.sorted()) listed and \(present.sorted()) not listed")
            }
        }
        let session = HTTPSession(guest)
        var steps: [(String, JSON)] = (v["steps"]?.arrayValue ?? []).enumerated().map { ("step \($0)", $1) }
        if (v["preamble"]?.stringValue ?? "hello") == "hello" {
            steps.insert(("the preamble's hello", helloStep(token: guest.token)), at: 0)
        }
        for (label, step) in steps {
            do {
                try session.step(step, versionDir: vector.versionDir)
            } catch let e as Failure {
                throw Failure("\(vector.area)/\(vector.name) over http, \(label): \(e)")
            }
        }
        return .passed
    }
}

/// The subset of JSON Schema 2020-12 the vectors' schemas use (v1/schemas/*.schema.json). A keyword it does not
/// implement is reported as an error, so a newer schema cannot pass by being half-read.
struct SchemaValidator {
    let root: JSON

    static let annotations: Set<String> = [
        "$schema", "$id", "$defs", "$comment", "title", "description", "default", "examples",
    ]

    func validate(_ value: JSON) -> [String] { validate(value, root, path: "$") }

    private func resolve(_ ref: String) -> JSON? {
        guard ref.hasPrefix("#") else { return nil }
        var node: JSON? = root
        for raw in ref.dropFirst().split(separator: "/") {
            let key = raw.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            node = node?[key]
        }
        return node
    }

    private func validate(_ v: JSON, _ schema: JSON, path: String) -> [String] {
        if case let .bool(b) = schema { return b ? [] : ["\(path): no value is allowed here"] }
        guard case let .object(s) = schema else { return ["\(path): a schema that is not an object"] }
        var errors: [String] = []
        let fail = { (m: String) in errors.append("\(path): \(m)") }
        for (k, arg) in s.sorted(by: { $0.key < $1.key }) {
            switch k {
            case _ where SchemaValidator.annotations.contains(k):
                continue
            case "$ref":
                guard let ref = arg.stringValue, let target = resolve(ref) else {
                    fail("cannot resolve $ref \(Conformance.short(arg))")
                    continue
                }
                errors += validate(v, target, path: path)
            case "type":
                let wanted = Set(arg.stringValue.map { [$0] } ?? (arg.arrayValue ?? []).compactMap(\.stringValue))
                if wanted.isDisjoint(with: Conformance.jsonTypes(v)) {
                    fail("\(Conformance.short(v)) is not of type \(wanted.sorted())")
                }
            case "enum":
                if !(arg.arrayValue ?? []).contains(where: { Conformance.strictEqual($0, v) }) {
                    fail("\(Conformance.short(v)) is not one of \(Conformance.short(arg))")
                }
            case "const":
                if !Conformance.strictEqual(arg, v) { fail("\(Conformance.short(v)) is not \(Conformance.short(arg))") }
            case "required":
                if case let .object(o) = v {
                    for r in (arg.arrayValue ?? []).compactMap(\.stringValue) where o[r] == nil {
                        fail("'\(r)' is a required property")
                    }
                }
            case "properties":
                if case let .object(o) = v, case let .object(props) = arg {
                    for (name, sub) in props.sorted(by: { $0.key < $1.key }) {
                        if let x = o[name] { errors += validate(x, sub, path: "\(path).\(name)") }
                    }
                }
            case "additionalProperties":
                if case let .object(o) = v {
                    let known = Set(s["properties"]?.objectValue?.keys.map { $0 } ?? [])
                    for (name, x) in o.sorted(by: { $0.key < $1.key }) where !known.contains(name) {
                        errors += validate(x, arg, path: "\(path).\(name)")
                    }
                }
            case "items":
                if case let .array(a) = v {
                    for (i, x) in a.enumerated() { errors += validate(x, arg, path: "\(path)[\(i)]") }
                }
            case "minItems", "maxItems":
                if case let .array(a) = v, let n = arg.intValue {
                    if k == "minItems" ? a.count < n : a.count > n { fail("\(a.count) items, \(k) \(n)") }
                }
            case "minLength", "maxLength":
                if case let .string(str) = v, let n = arg.intValue {
                    let len = str.unicodeScalars.count
                    if k == "minLength" ? len < n : len > n { fail("length \(len), \(k) \(n)") }
                }
            case "minimum", "maximum":
                if let x = v.doubleValue, let n = arg.doubleValue {
                    if k == "minimum" ? x < n : x > n { fail("\(x) is outside \(k) \(n)") }
                }
            case "pattern":
                if case let .string(str) = v {
                    guard let p = arg.stringValue, let re = try? NSRegularExpression(pattern: p) else {
                        fail("bad pattern \(Conformance.short(arg))")
                        continue
                    }
                    let range = NSRange(str.startIndex..<str.endIndex, in: str)
                    if re.firstMatch(in: str, range: range) == nil { fail("'\(str)' does not match \(p)") }
                }
            case "allOf":
                for sub in arg.arrayValue ?? [] { errors += validate(v, sub, path: path) }
            case "anyOf":
                if !(arg.arrayValue ?? []).contains(where: { validate(v, $0, path: path).isEmpty }) {
                    fail("\(Conformance.short(v)) matches none of anyOf")
                }
            case "oneOf":
                let n = (arg.arrayValue ?? []).filter { validate(v, $0, path: path).isEmpty }.count
                if n != 1 { fail("\(Conformance.short(v)) matches \(n) of oneOf, not exactly 1") }
            case "not":
                if validate(v, arg, path: path).isEmpty { fail("\(Conformance.short(v)) matches a not") }
            case "if":
                if validate(v, arg, path: path).isEmpty {
                    if let then = s["then"] { errors += validate(v, then, path: path) }
                } else if let els = s["else"] {
                    errors += validate(v, els, path: path)
                }
            case "then", "else":
                continue  // applied with "if"
            default:
                fail("schema keyword \(k) is not implemented by this validator")
            }
        }
        return errors
    }
}
