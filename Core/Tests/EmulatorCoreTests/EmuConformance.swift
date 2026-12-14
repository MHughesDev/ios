import Foundation

@testable import EmulatorCore

/// A runner for DeviceLab's devicelab-emu conformance vectors (DeviceLab's
/// docs/api/emulator-protocol-conformance/README.md), played over real loopback TCP against `EmulatorControlServer`.
/// The format's rules (variables, steps, matchers, the checks on every line, the probes) are the README's; this file
/// only implements them, mirroring DeviceLab's reference runner (apps/api/tests/engines/emulator/emu_conformance.py)
/// and the matchers of the guest vectors' runner (runner/GuestProtocol/Tests/.../Conformance.swift).
///
/// The vector files are a pinned copy (Core/conformance/DEVICELAB_SHA, fetched with Core/scripts/fetch-conformance.sh),
/// so the tests need no network.
enum EmuConformance {
    static let protocolName = "devicelab-emu/1"
    static let format = "devicelab-emu-conformance/1"
    static let preambleID = 0
    static let readTimeout: TimeInterval = 10

    /// Core/conformance/, found from this file's path (Core/Tests/EmulatorCoreTests/).
    static let root: URL = {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { u.deleteLastPathComponent() }
        return u.appendingPathComponent("conformance")
    }()

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    /// The probe or the vector does not apply to this emulator.
    struct Skipped: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    struct Vector {
        let version: String
        let area: String
        let data: JSONValue
        var name: String { data["name"]?.stringValue ?? "?" }
        var versionDir: URL { EmuConformance.root.appendingPathComponent(version) }
    }

    struct Target {
        var port: Int
        var token: String
        var guestToken = "conformance-guest-token-0123456789abcdef"
        var image: String?
        var model: String?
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
            let doc = try JSONValue.decode(Data(contentsOf: f))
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

    // MARK: variables

    static let fallback = ["cpus": 2, "memory_mb": 2048, "disk_gb": 16]

    /// The values a vector may name with {{name}} or {"$var": name}. A variable that does not apply to this emulator is
    /// left out, and a vector whose `requires.variables` names it is skipped.
    static func variables(hello: JSONValue, target: Target) -> [String: JSONValue] {
        var v: [String: JSONValue] = [
            "token": .string(target.token), "guest_token": .string(target.guestToken),
            "device": .string("conf-" + randomHex(4)), "device2": .string("conf-" + randomHex(4)),
            "missing_device": .string("conf-missing-" + randomHex(4)),
        ]
        let images = hello["images"]?.arrayValue ?? []
        let automatic = images.first { $0["setup"]?.stringValue == "automatic" }
        guard let image = images.first(where: { $0["id"]?.stringValue == target.image }) ?? automatic ?? images.first,
            let imageID = image["id"]?.stringValue
        else { return v }
        func models(for id: String) -> [JSONValue] {
            (hello["models"]?.arrayValue ?? []).filter { model in
                guard let list = model["images"]?.arrayValue else { return true }
                return list.contains(.string(id))
            }
        }
        let fitting = models(for: imageID)
        guard let model = fitting.first(where: { $0["id"]?.stringValue == target.model }) ?? fitting.first,
            let modelID = model["id"]?.stringValue
        else { return v }
        v["image"] = .string(imageID)
        v["model"] = .string(modelID)
        let limits = hello["limits"] ?? .null
        for key in ["cpus", "memory_mb", "disk_gb"] {
            if let limit = limits[key], case .object = limit {
                v[key] = limit["default"]
                v["over_\(key)"] = .int((limit["max"]?.intValue ?? 0) + 1)
                v["under_\(key)"] = .int((limit["min"]?.intValue ?? 0) - 1)
            } else {
                v[key] = .int(fallback[key]!)
                v["unbounded_\(key)"] = .int(64 * fallback[key]!)
            }
        }
        v["spec"] = ["image": .string(imageID), "model": .string(modelID), "cpus": v["cpus"]!, "memory_mb": v["memory_mb"]!,
                     "disk_gb": v["disk_gb"]!]
        if image["setup"]?.stringValue == "automatic" { v["automatic_image"] = .string(imageID) }
        for other in images where other["setup"]?.stringValue == "interactive" {
            guard let otherID = other["id"]?.stringValue, let first = models(for: otherID).first else { continue }
            v["interactive_image"] = .string(otherID)
            v["interactive_spec"] = ["image": .string(otherID), "model": first["id"] ?? .null, "cpus": v["cpus"]!,
                                     "memory_mb": v["memory_mb"]!, "disk_gb": v["disk_gb"]!]
            break
        }
        let d = model["display"] ?? .null
        let width = d["width"]?.intValue ?? 0, height = d["height"]?.intValue ?? 0
        v["width"] = .int(width); v["height"] = .int(height); v["scale"] = d["scale"] ?? .null
        v["right_x"] = .int(width - 1); v["bottom_y"] = .int(height - 1); v["outside_x"] = .int(width)
        if model["fixed_display"] == .bool(true) {
            v["wrong_display"] = ["width": .int(width + 16), "height": .int(height), "scale": d["scale"] ?? .null]
        } else if let ld = limits["display"], case .object = ld {
            v["over_width"] = .int((ld["width"]?["max"]?.intValue ?? 0) + 1)
            let smallW = max(ld["width"]?["min"]?.intValue ?? 0, width - 64)
            let smallH = max(ld["height"]?["min"]?.intValue ?? 0, height - 64)
            v["smaller_display"] = ["width": .int(smallW), "height": .int(smallH), "scale": d["scale"] ?? .null]
            v["smaller_width"] = .int(smallW); v["smaller_height"] = .int(smallH)
        }
        let buttons = (model["buttons"]?.arrayValue ?? []).compactMap(\.stringValue)
        if let first = buttons.first { v["button"] = .string(first) }
        if let missing = ["home", "power", "volume_up", "volume_down", "shake", "siri"].first(where: { !buttons.contains($0) }) {
            v["missing_button"] = .string(missing)
        }
        // `shake` has no capability: the model's `buttons` list gates it.
        if buttons.contains("shake") { v["shake_button"] = "shake" }
        return v
    }

    static func randomHex(_ bytes: Int) -> String {
        (0..<bytes).map { _ in String(format: "%02x", Int.random(in: 0...255)) }.joined()
    }

    /// Replaces {"$var": name} with its value and {{name}} inside strings with a string or number variable.
    static func resolve(_ value: JSONValue, _ vars: [String: JSONValue]) throws -> JSONValue {
        switch value {
        case .string(var text):
            while let start = text.range(of: "{{"), let end = text.range(of: "}}", range: start.upperBound..<text.endIndex) {
                let name = String(text[start.upperBound..<end.lowerBound])
                switch vars[name] {
                case .string(let s)?: text.replaceSubrange(start.lowerBound..<end.upperBound, with: s)
                case .int(let n)?: text.replaceSubrange(start.lowerBound..<end.upperBound, with: String(n))
                default: throw Failure("the vector names an unknown variable {{\(name)}}")
                }
            }
            return .string(text)
        case .array(let a): return .array(try a.map { try resolve($0, vars) })
        case .object(let o):
            if o.count == 1, let name = o["$var"]?.stringValue {
                guard let found = vars[name] else { throw Failure("the vector names an unknown variable \(name)") }
                return found
            }
            return .object(try o.mapValues { try resolve($0, vars) })
        default: return value
        }
    }

    static func pointer(_ doc: JSONValue, _ pointer: String) -> JSONValue? {
        var node: JSONValue? = doc
        for raw in pointer.split(separator: "/", omittingEmptySubsequences: true) {
            let key = raw.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            if case let .array(a)? = node { node = Int(key).flatMap { $0 < a.count ? a[$0] : nil } } else { node = node?[key] }
        }
        return node
    }

    // MARK: what is sent

    /// Replaces the generators ($repeat) with the values they stand for.
    static func expand(_ v: JSONValue) -> JSONValue {
        switch v {
        case let .array(a): return .array(a.map(expand))
        case let .object(o):
            if o.count == 1, let g = o["$repeat"] {
                return .string(String(repeating: g["text"]?.stringValue ?? "", count: g["count"]?.intValue ?? 0))
            }
            if o.count == 1, let g = o["$base64"] {
                let byte = UInt8(truncatingIfNeeded: g["byte"]?.intValue ?? 0)
                return .string(Data(repeating: byte, count: g["count"]?.intValue ?? 0).base64EncodedString())
            }
            return .object(o.mapValues(expand))
        default: return v
        }
    }

    /// The message's bytes (`send.request` as compact UTF-8 JSON, or the `send.raw` segments) and whether a newline follows.
    static func encode(_ send: JSONValue) throws -> (data: Data, newline: Bool) {
        let newline = send["newline"] != .bool(false)
        if let request = send["request"] { return (expand(request).encoded(), newline) }
        guard let segments = send["raw"]?.arrayValue else { throw Failure("a send with neither request nor raw") }
        var data = Data()
        for seg in segments {
            if let text = seg["text"]?.stringValue {
                data.append(Data(text.utf8))
            } else if let b64 = seg["base64"]?.stringValue {
                guard let d = Data(base64Encoded: b64) else { throw Failure("bad base64 segment") }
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
        return (data, newline)
    }

    // MARK: matching

    static func isOperator(_ m: JSONValue) -> (String, JSONValue)? {
        guard case let .object(o) = m, o.count == 1, let (k, v) = o.first, k.hasPrefix("$") else { return nil }
        return (k, v)
    }

    static func strictEqual(_ a: JSONValue, _ b: JSONValue) -> Bool {
        switch (a, b) {
        case let (.bool(x), .bool(y)): return x == y
        case (.bool, _), (_, .bool): return false
        case (.int, _), (.double, _):
            guard let x = a.doubleValue, let y = b.doubleValue else { return false }
            if case let .int(i) = a, case let .int(j) = b { return i == j }
            return x == y
        case let (.array(x), .array(y)): return x.count == y.count && zip(x, y).allSatisfy { strictEqual($0, $1) }
        case let (.object(x), .object(y)): return Set(x.keys) == Set(y.keys) && x.allSatisfy { k, v in strictEqual(v, y[k]!) }
        default: return a == b
        }
    }

    static func jsonTypes(_ v: JSONValue) -> Set<String> {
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

    static func inBounds(_ n: Double, _ b: JSONValue) -> Bool {
        (b["min"]?.doubleValue ?? n) <= n && n <= (b["max"]?.doubleValue ?? n)
    }

    static func short(_ v: JSONValue?) -> String {
        guard let v else { return "<missing>" }
        let s = String(decoding: v.encoded(), as: UTF8.self)
        return s.count > 200 ? String(s.prefix(200)) + "…" : s
    }

    /// nil when `actual` (nil: a key that is not there) satisfies matcher `m`, else why not.
    static func match(_ m: JSONValue, _ actual: JSONValue?, versionDir: URL, path: String = "$") -> String? {
        if let (op, arg) = isOperator(m) { return matchOperator(op, arg, actual, versionDir: versionDir, path: path) }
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

    static func matchOperator(_ op: String, _ arg: JSONValue, _ actual: JSONValue?, versionDir: URL, path: String) -> String? {
        switch op {
        case "$absent": return actual == nil ? nil : "\(path): expected no such key, got \(short(actual))"
        case "$any_of":
            let whys = (arg.arrayValue ?? []).map { match($0, actual, versionDir: versionDir, path: path) }
            return whys.contains { $0 == nil } ? nil : whys.compactMap { $0 }.joined(separator: " / ")
        case "$all_of":
            for sub in arg.arrayValue ?? [] {
                if let why = match(sub, actual, versionDir: versionDir, path: path) { return why }
            }
            return nil
        case "$not":
            return match(arg, actual, versionDir: versionDir, path: path) == nil ? "\(path): matched what it must not" : nil
        default: break
        }
        guard let actual else { return "\(path): missing" }
        let fail = "\(path): \(op) \(short(arg)) does not hold for \(short(actual))"
        switch op {
        case "$any": return nil
        case "$eq": return strictEqual(arg, actual) ? nil : fail
        case "$type":
            let wanted = Set(arg.stringValue.map { [$0] } ?? (arg.arrayValue ?? []).compactMap(\.stringValue))
            return wanted.isDisjoint(with: jsonTypes(actual)) ? fail : nil
        case "$one_of": return (arg.arrayValue ?? []).contains { strictEqual($0, actual) } ? nil : fail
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
            case let .string(s): n = s.unicodeScalars.count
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
                let schema = try JSONValue.decode(Data(contentsOf: versionDir.appendingPathComponent(rel)))
                return SchemaValidator(root: schema).validate(actual).first.map { "\(path): \(rel): \($0)" }
            } catch {
                return "\(path): cannot read \(rel): \(error)"
            }
        default: return "\(path): unknown operator \(op)"
        }
    }

    // MARK: every line

    /// The rules every line from the emulator meets (README, "Every line"). Returns whether it is an event, and it parsed.
    static func checkLine(_ text: [UInt8], target: Target) throws -> (isEvent: Bool, value: JSONValue) {
        let data = Data(text)
        for (secret, what) in [(target.token, "the control token"), (target.guestToken, "the guest token")]
        where !secret.isEmpty && data.range(of: Data(secret.utf8)) != nil {
            throw Failure("a line from the emulator contains \(what)")
        }
        guard let msg = try? JSONValue.decode(data) else {
            throw Failure("a line is not JSON: \(String(decoding: text.prefix(200), as: UTF8.self))")
        }
        if case let .object(o) = msg, o["event"] != nil, o["id"] == nil {
            guard o["event"]?.stringValue != nil, case .object? = o["data"] else {
                throw Failure("an event without a string event and an object data: \(short(msg))")
            }
            if o["result"] != nil || o["error"] != nil { throw Failure("an event with a result or an error: \(short(msg))") }
            return (true, msg)
        }
        let resp = try checkResponse(data, token: target.token)
        if let e = resp["error"], let details = e["details"], case .object = details {} else if resp["error"]?["details"] != nil {
            throw Failure("error details that are not an object: \(short(resp["error"]))")
        }
        return (false, resp)
    }

    /// The rules every response meets (guest README, "Every response"). Returns it parsed.
    static func checkResponse(_ body: Data, token: String) throws -> JSONValue {
        if !token.isEmpty, body.range(of: Data(token.utf8)) != nil { throw Failure("a response contains the token") }
        guard let resp = try? JSONValue.decode(body) else {
            throw Failure("a response is not JSON: \(String(decoding: body.prefix(200), as: UTF8.self))")
        }
        guard case let .object(o) = resp, let id = o["id"] else { throw Failure("a response is not an object with an id: \(short(resp))") }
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

    // MARK: the control connection

    final class Session {
        let target: Target
        let versionDir: URL
        var vars: [String: JSONValue]
        let stream: TCPStream
        var buffer: [UInt8] = []
        var backlog: [JSONValue] = []
        var bridges: [String: Bridge] = [:]

        init(target: Target, versionDir: URL, vars: [String: JSONValue]) throws {
            guard let stream = TCPStream.connect(port: target.port) else { throw Failure("cannot connect to the emulator") }
            self.target = target
            self.versionDir = versionDir
            self.vars = vars
            self.stream = stream
        }

        func close() {
            for bridge in bridges.values { bridge.close() }
            stream.close()
        }

        /// The next non-empty line, or a failure when nothing comes in time or the emulator closes the connection.
        func readLine() throws -> [UInt8] {
            let deadline = Date().addingTimeInterval(EmuConformance.readTimeout)
            while true {
                if let newline = buffer.firstIndex(of: 10) {
                    var line = Array(buffer[0..<newline])
                    buffer.removeFirst(newline + 1)
                    if line.last == 13 { line.removeLast() }
                    if !line.isEmpty { return line }
                    continue
                }
                let left = deadline.timeIntervalSinceNow
                guard left > 0, stream.waitReadable(timeout: left) else { throw Failure("nothing came in time") }
                let chunk = stream.read(max: 1 << 20)
                if chunk.isEmpty { throw Failure("the emulator closed the connection") }
                buffer += chunk
            }
        }

        func step(_ raw: JSONValue) throws {
            let step = try EmuConformance.resolve(raw, vars)
            if let probe = step["probe"] {
                guard let check = probe["check"]?.stringValue, let name = probe["endpoint"]?.stringValue else {
                    throw Failure("a probe needs a check and an endpoint")
                }
                return try EmuConformance.probe(check, try endpoint(name))
            }
            let send = step["send"]
            if let send, send["to"] != nil { return try bridgeStep(send, step["expect"]?.arrayValue ?? []) }
            if let send {
                let (data, newline) = try EmuConformance.encode(send)
                let ok = stream.write(data + (newline ? Data([10]) : Data()))
                if !ok, !(step["then_closed"] == .bool(true) && (step["expect"]?.arrayValue ?? []).isEmpty) {
                    throw Failure("the emulator closed the connection")
                }
            }
            var pending = step["expect"]?.arrayValue ?? []
            // Events that came during an earlier step count first, oldest first.
            for event in backlog {
                if let hit = pending.firstIndex(where: {
                    $0["event"] != nil && EmuConformance.match($0["event"]!, event, versionDir: versionDir) == nil
                }) {
                    pending.remove(at: hit)
                    backlog.removeAll { $0 == event }
                }
            }
            while !pending.isEmpty {
                let (isEvent, msg) = try EmuConformance.checkLine(try readLine(), target: target)
                if isEvent {
                    if let hit = pending.firstIndex(where: {
                        $0["event"] != nil && EmuConformance.match($0["event"]!, msg, versionDir: versionDir) == nil
                    }) { pending.remove(at: hit) } else { backlog.append(msg) }
                    continue
                }
                let whys = pending.map { e in
                    e["response"].map { EmuConformance.match($0, msg, versionDir: versionDir) } ?? "an event"
                }
                guard let i = whys.firstIndex(where: { $0 == nil }) else {
                    throw Failure("unexpected response \(EmuConformance.short(msg)): \(whys.compactMap { $0 }.joined(separator: "; "))")
                }
                if case let .object(captures)? = pending[i]["capture"] {
                    for (name, ptr) in captures {
                        guard let found = EmuConformance.pointer(msg, ptr.stringValue ?? "") else {
                            throw Failure("cannot capture \(ptr) from \(EmuConformance.short(msg))")
                        }
                        vars[name] = found
                    }
                }
                pending.remove(at: i)
            }
            if step["then_closed"] == .bool(true) {
                let deadline = Date().addingTimeInterval(EmuConformance.readTimeout)
                while true {
                    let left = deadline.timeIntervalSinceNow
                    guard left > 0, stream.waitReadable(timeout: left) else { throw Failure("the emulator did not close the connection") }
                    let rest = stream.read()
                    if rest.isEmpty { break }
                    if !rest.allSatisfy({ $0 == 10 || $0 == 13 || $0 == 32 }) {
                        throw Failure("the emulator sent more before closing: \(String(decoding: rest.prefix(200), as: UTF8.self))")
                    }
                }
            }
        }

        func endpoint(_ name: String) throws -> JSONValue {
            guard let ep = vars[name], case .object = ep else { throw Failure("no endpoint captured as \(name)") }
            return ep
        }

        func bridgeStep(_ send: JSONValue, _ expect: [JSONValue]) throws {
            guard let name = send["to"]?.stringValue else { throw Failure("a bridge step names no bridge") }
            let ep = try endpoint(name)
            guard ep["host"]?.stringValue == "127.0.0.1" else { throw Failure("the guest bridge is not on 127.0.0.1: \(EmuConformance.short(ep))") }
            if bridges[name] == nil { bridges[name] = try Bridge(ep, guestToken: target.guestToken) }
            let bridge = bridges[name]!
            var plain = send.objectValue ?? [:]
            plain["to"] = nil
            let (data, _) = try EmuConformance.encode(.object(plain))
            try bridge.send(data)
            for e in expect {
                guard let matcher = e["response"] else { throw Failure("a step sent over a guest bridge expects responses only") }
                let resp = try bridge.read()
                if let why = EmuConformance.match(matcher, resp, versionDir: versionDir) {
                    throw Failure("guest response \(EmuConformance.short(resp)): \(why)")
                }
            }
        }
    }

    /// A connection through a guest bridge: `devicelab-guest/1` over HTTP (`POST /rpc`) with the guest token.
    final class Bridge {
        let stream: TCPStream
        let host: String
        let guestToken: String
        var last = Data()

        init(_ ep: JSONValue, guestToken: String) throws {
            guard ep["transport"]?.stringValue == "http", let port = ep["port"]?.intValue, let stream = TCPStream.connect(port: port) else {
                throw Failure("a guest bridge that cannot be reached over http: \(EmuConformance.short(ep))")
            }
            self.stream = stream
            self.guestToken = guestToken
            host = "127.0.0.1:\(port)"
        }

        func close() { stream.close() }

        func send(_ body: Data) throws {
            let head = "POST /rpc HTTP/1.1\r\nHost: \(host)\r\nContent-Type: application/json\r\nAuthorization: Bearer \(guestToken)\r\n"
                + "Content-Length: \(body.count)\r\n\r\n"
            guard stream.write(Data(head.utf8) + body) else { throw Failure("the guest bridge closed the connection") }
            var buffer: [UInt8] = []
            while buffer.firstRange(of: [13, 10, 13, 10]) == nil {
                guard stream.waitReadable(timeout: EmuConformance.readTimeout) else { throw Failure("no answer through the guest bridge in time") }
                let chunk = stream.read()
                if chunk.isEmpty { throw Failure("the guest bridge closed the connection") }
                buffer += chunk
            }
            let range = buffer.firstRange(of: [13, 10, 13, 10])!
            let text = String(decoding: buffer[0..<range.lowerBound], as: UTF8.self)
            var length = 0
            for line in text.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                length = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
            while buffer.count < range.upperBound + length {
                guard stream.waitReadable(timeout: EmuConformance.readTimeout) else { throw Failure("no answer through the guest bridge in time") }
                let chunk = stream.read()
                if chunk.isEmpty { throw Failure("the guest bridge closed the connection") }
                buffer += chunk
            }
            last = Data(buffer[range.upperBound..<range.upperBound + length])
        }

        func read() throws -> JSONValue { try EmuConformance.checkResponse(last, token: guestToken) }
    }

    // MARK: probes of the endpoints the emulator hands out

    static func probe(_ check: String, _ ep: JSONValue) throws {
        switch check {
        case "frames-jpeg": try readFrames(ep, encoding: "jpeg")
        case "frames-h264":
            guard (ep["encodings"]?.arrayValue ?? []).contains(.string("h264")) else { throw Skipped("the frames endpoint offers no h264") }
            try readFrames(ep, encoding: "h264")
        case "frames-unauthorized":
            for token in [nil, "wrong-" + (ep["token"]?.stringValue ?? "")] {
                let r = try upgrade(ep, query: "encoding=jpeg", token: token)
                guard r.status == 401 else { throw Failure("HTTP \(r.status) for a missing or wrong token, expected 401") }
                r.stream.close()
            }
        case "frames-bad-encoding":
            let r = try upgrade(ep, query: "encoding=gif", token: ep["token"]?.stringValue)
            defer { r.stream.close() }
            guard r.status == 400 else { throw Failure("HTTP \(r.status) for encoding=gif, expected 400") }
        default: throw Failure("unknown or unimplemented probe \(check)")
        }
    }

    struct Upgraded {
        var status: Int
        var stream: TCPStream
        var rest: [UInt8]
        var headers: [String: String]
    }

    static func upgrade(_ ep: JSONValue, query: String, token: String?) throws -> Upgraded {
        guard ep["kind"]?.stringValue == "frames", let url = ep["url"]?.stringValue, url.hasPrefix("ws://127.0.0.1:") else {
            throw Failure("not a frames endpoint on 127.0.0.1: \(short(ep))")
        }
        let rest = url.dropFirst("ws://127.0.0.1:".count)
        guard let slash = rest.firstIndex(of: "/"), let port = Int(rest[..<slash]), let stream = TCPStream.connect(port: port) else {
            throw Failure("cannot connect to \(url)")
        }
        let path = String(rest[slash...]) + (url.contains("?") ? "&" : "?") + query
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        var request = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n"
        if let token { request += "Authorization: Bearer \(token)\r\n" }
        request += "\r\n"
        guard stream.write(Array(request.utf8)) else { throw Failure("the frames endpoint closed the connection") }
        var buffer: [UInt8] = []
        while buffer.firstRange(of: [13, 10, 13, 10]) == nil {
            guard stream.waitReadable(timeout: readTimeout) else { throw Failure("the frames endpoint did not answer") }
            let chunk = stream.read()
            if chunk.isEmpty { throw Failure("the frames endpoint closed the connection") }
            buffer += chunk
        }
        let range = buffer.firstRange(of: [13, 10, 13, 10])!
        let lines = String(decoding: buffer[0..<range.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        guard let status = lines[0].split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
            throw Failure("a bad HTTP status line: \(lines[0])")
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        if status == 101, headers["sec-websocket-accept"] != WebSocket.acceptKey(for: key) {
            throw Failure("the handshake's Sec-WebSocket-Accept is wrong")
        }
        return Upgraded(status: status, stream: stream, rest: Array(buffer[range.upperBound...]), headers: headers)
    }

    static func readFrames(_ ep: JSONValue, encoding: String) throws {
        let r = try upgrade(ep, query: "encoding=\(encoding)", token: ep["token"]?.stringValue)
        defer { r.stream.close() }
        guard r.status == 101 else { throw Failure("the frames socket was refused: HTTP \(r.status)") }
        var reader = WebSocket.ServerReader()
        reader.feed(r.rest)
        func next() throws -> WebSocket.Message {
            let deadline = Date().addingTimeInterval(readTimeout)
            while true {
                if let message = try reader.next() { return message }
                let left = deadline.timeIntervalSinceNow
                guard left > 0, r.stream.waitReadable(timeout: left) else { throw Failure("the frames socket sent nothing in time") }
                let chunk = r.stream.read()
                if chunk.isEmpty { throw Failure("the frames socket closed") }
                reader.feed(chunk)
            }
        }
        let header = try next()
        guard header.opcode == .text, let parsed = try? JSONValue.decode(Data(header.payload)) else {
            throw Failure("the first message is not a text header")
        }
        let want: JSONValue = [
            "type": "header", "encoding": .string(encoding), "mime": .string(encoding == "jpeg" ? "image/jpeg" : "video/h264"),
            "width": ep["width"] ?? .null, "height": ep["height"] ?? .null,
        ]
        if let why = match(want, parsed, versionDir: root) { throw Failure("frames header \(short(parsed)): \(why)") }
        let frame = try next()
        guard frame.opcode == .binary else { throw Failure("the first frame is not binary") }
        guard encoding == "jpeg" else { throw Failure("no H.264 checker: this emulator offers none") }
        guard frame.payload.starts(with: [0xFF, 0xD8]), frame.payload.suffix(2) == [0xFF, 0xD9] else {
            throw Failure("the first frame is not a JPEG picture")
        }
        let size = ImageSize.read(Data(frame.payload))
        guard size?.width == ep["width"]?.intValue, size?.height == ep["height"]?.intValue else {
            throw Failure("the JPEG is \(size.map { "\($0.width)x\($0.height)" } ?? "of unknown size"), the screen \(short(ep["width"]))x\(short(ep["height"]))")
        }
    }

    // MARK: running a vector

    static func helloStep() -> JSONValue {
        [
            "send": ["request": ["id": .int(preambleID), "method": "hello",
                                 "params": ["protocol": .string(protocolName), "token": "{{token}}"]]],
            "expect": [["response": ["id": .int(preambleID), "result": ["capabilities": ["$type": "array"]]]]],
        ]
    }

    /// Says `hello` on a connection of its own, for what `requires` is checked against.
    static func probeHello(_ target: Target) throws -> JSONValue {
        let s = try Session(target: target, versionDir: root, vars: ["token": .string(target.token)])
        defer { s.close() }
        let request: JSONValue = ["id": .int(preambleID), "method": "hello",
                                  "params": ["protocol": .string(protocolName), "token": .string(target.token)]]
        _ = s.stream.write(Data(request.encoded()) + Data([10]))
        let (_, resp) = try checkLine(try s.readLine(), target: target)
        guard let result = resp["result"] else { throw Failure("the probe hello failed: \(short(resp))") }
        return result
    }

    /// Why a vector's `requires` does not hold for this emulator, or nil.
    static func unmet(_ requires: JSONValue?, hello: JSONValue, vars: [String: JSONValue]) -> String? {
        guard let requires else { return nil }
        let served: Set<String> = ["hello", "health", "logs", "list", "shutdown", "create", "start", "stop", "reset", "delete", "screen", "guest_connect"]
        let caps = Set((hello["capabilities"]?.arrayValue ?? []).compactMap(\.stringValue)).union(served)
        let screens = Set((hello["screens"]?.arrayValue ?? []).compactMap(\.stringValue))
        func names(_ key: String) -> Set<String> { Set((requires[key]?.arrayValue ?? []).compactMap(\.stringValue)) }
        let checks: [(Set<String>, String)] = [
            (names("capabilities").subtracting(caps), "capabilities not listed"),
            (names("capabilities_absent").intersection(caps), "capabilities listed"),
            (names("screens").subtracting(screens), "screens not served"),
            (names("screens_absent").intersection(screens), "screens served"),
            (names("variables").subtracting(vars.keys), "variables that do not apply"),
        ]
        let whys = checks.filter { !$0.0.isEmpty }.map { "\($0.1): \($0.0.sorted())" }
        return whys.isEmpty ? nil : whys.joined(separator: "; ")
    }

    /// Stops (forced) and deletes the vector's devices, whatever state they were left in. Answers are not checked.
    static func cleanup(_ target: Target, devices: [String]) {
        guard let s = try? Session(target: target, versionDir: root, vars: [:]) else { return }
        defer { s.close() }
        var rid = 0
        func rpc(_ method: String, _ params: JSONValue) -> JSONValue? {
            rid += 1
            let id = rid
            _ = s.stream.write(Data((["id": .int(id), "method": .string(method), "params": params] as JSONValue).encoded()) + Data([10]))
            while let line = try? s.readLine() {
                if let msg = try? JSONValue.decode(Data(line)), msg["id"] == .int(id) { return msg }
            }
            return nil
        }
        _ = rpc("hello", ["protocol": .string(protocolName), "token": .string(target.token)])
        for device in devices {
            for _ in 0..<100 {
                guard let listed = rpc("list", [:]),
                    let record = (listed["result"]?["devices"]?.arrayValue ?? []).first(where: { $0["id"]?.stringValue == device })
                else { break }
                switch record["state"]?.stringValue ?? "" {
                case "stopped", "error": _ = rpc("delete", ["device": .string(device)])
                case "starting", "running", "stopping": _ = rpc("stop", ["device": .string(device), "force": true]); usleep(50_000)
                default: usleep(50_000)
                }
            }
        }
    }

    /// Plays `vector`. Throws `Failure`, or `Skipped` when the emulator does not meet `requires`.
    static func run(_ vector: Vector, target: Target) throws {
        let hello = try probeHello(target)
        let vars = variables(hello: hello, target: target)
        if let why = unmet(vector.data["requires"], hello: hello, vars: vars) { throw Skipped("\(vector.name): \(why)") }
        let s = try Session(target: target, versionDir: vector.versionDir, vars: vars)
        defer {
            s.close()
            cleanup(target, devices: [vars["device"]?.stringValue, vars["device2"]?.stringValue].compactMap { $0 })
        }
        var steps: [(String, JSONValue)] = (vector.data["steps"]?.arrayValue ?? []).enumerated().map { ("step \($0)", $1) }
        if (vector.data["preamble"]?.stringValue ?? "hello") == "hello" { steps.insert(("the preamble's hello", helloStep()), at: 0) }
        for (label, step) in steps {
            do {
                try s.step(step)
            } catch let e as Failure {
                throw Failure("\(vector.area)/\(vector.name), \(label): \(e)")
            }
        }
    }
}

/// The subset of JSON Schema 2020-12 the vectors' schemas use (v1/schemas/*.schema.json). A keyword it does not
/// implement is reported as an error, so a newer schema cannot pass by being half-read.
struct SchemaValidator {
    let root: JSONValue

    static let annotations: Set<String> = ["$schema", "$id", "$defs", "$comment", "title", "description", "default", "examples"]

    func validate(_ value: JSONValue) -> [String] { validate(value, root, path: "$") }

    private func resolve(_ ref: String) -> JSONValue? {
        guard ref.hasPrefix("#") else { return nil }
        var node: JSONValue? = root
        for raw in ref.dropFirst().split(separator: "/") {
            let key = raw.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            node = node?[key]
        }
        return node
    }

    private func validate(_ v: JSONValue, _ schema: JSONValue, path: String) -> [String] {
        if case let .bool(b) = schema { return b ? [] : ["\(path): no value is allowed here"] }
        guard case let .object(s) = schema else { return ["\(path): a schema that is not an object"] }
        var errors: [String] = []
        let fail = { (m: String) in errors.append("\(path): \(m)") }
        for (k, arg) in s.sorted(by: { $0.key < $1.key }) {
            switch k {
            case _ where SchemaValidator.annotations.contains(k): continue
            case "$ref":
                guard let ref = arg.stringValue, let target = resolve(ref) else {
                    fail("cannot resolve $ref \(EmuConformance.short(arg))")
                    continue
                }
                errors += validate(v, target, path: path)
            case "type":
                let wanted = Set(arg.stringValue.map { [$0] } ?? (arg.arrayValue ?? []).compactMap(\.stringValue))
                if wanted.isDisjoint(with: EmuConformance.jsonTypes(v)) { fail("\(EmuConformance.short(v)) is not of type \(wanted.sorted())") }
            case "enum":
                if !(arg.arrayValue ?? []).contains(where: { EmuConformance.strictEqual($0, v) }) {
                    fail("\(EmuConformance.short(v)) is not one of \(EmuConformance.short(arg))")
                }
            case "const":
                if !EmuConformance.strictEqual(arg, v) { fail("\(EmuConformance.short(v)) is not \(EmuConformance.short(arg))") }
            case "required":
                if case let .object(o) = v {
                    for r in (arg.arrayValue ?? []).compactMap(\.stringValue) where o[r] == nil { fail("'\(r)' is a required property") }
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
                if case let .array(a) = v { for (i, x) in a.enumerated() { errors += validate(x, arg, path: "\(path)[\(i)]") } }
            case "minItems", "maxItems":
                if case let .array(a) = v, let n = arg.intValue, k == "minItems" ? a.count < n : a.count > n { fail("\(a.count) items, \(k) \(n)") }
            case "minProperties", "maxProperties":
                if case let .object(o) = v, let n = arg.intValue, k == "minProperties" ? o.count < n : o.count > n {
                    fail("\(o.count) properties, \(k) \(n)")
                }
            case "uniqueItems":
                if case let .array(a) = v, arg == .bool(true) {
                    for i in a.indices { for j in a.indices where j > i && EmuConformance.strictEqual(a[i], a[j]) { fail("items \(i) and \(j) are equal") } }
                }
            case "minLength", "maxLength":
                if case let .string(str) = v, let n = arg.intValue {
                    let len = str.unicodeScalars.count
                    if k == "minLength" ? len < n : len > n { fail("length \(len), \(k) \(n)") }
                }
            case "minimum", "maximum":
                if let x = v.doubleValue, let n = arg.doubleValue, k == "minimum" ? x < n : x > n { fail("\(x) is outside \(k) \(n)") }
            case "pattern":
                if case let .string(str) = v {
                    guard let p = arg.stringValue, let re = try? NSRegularExpression(pattern: p) else {
                        fail("bad pattern \(EmuConformance.short(arg))")
                        continue
                    }
                    if re.firstMatch(in: str, range: NSRange(str.startIndex..<str.endIndex, in: str)) == nil { fail("'\(str)' does not match \(p)") }
                }
            case "allOf":
                for sub in arg.arrayValue ?? [] { errors += validate(v, sub, path: path) }
            case "anyOf":
                if !(arg.arrayValue ?? []).contains(where: { validate(v, $0, path: path).isEmpty }) { fail("\(EmuConformance.short(v)) matches none of anyOf") }
            case "oneOf":
                let n = (arg.arrayValue ?? []).filter { validate(v, $0, path: path).isEmpty }.count
                if n != 1 { fail("\(EmuConformance.short(v)) matches \(n) of oneOf, not exactly 1") }
            case "not":
                if validate(v, arg, path: path).isEmpty { fail("\(EmuConformance.short(v)) matches a not") }
            case "if":
                if validate(v, arg, path: path).isEmpty {
                    if let then = s["then"] { errors += validate(v, then, path: path) }
                } else if let els = s["else"] {
                    errors += validate(v, els, path: path)
                }
            case "then", "else": continue
            default: fail("schema keyword \(k) is not implemented by this validator")
            }
        }
        return errors
    }
}
