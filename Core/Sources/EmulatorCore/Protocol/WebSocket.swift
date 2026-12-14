import Foundation

/// SHA-1, only for the WebSocket handshake's `Sec-WebSocket-Accept` (RFC 6455 section 4.2.2). It protects nothing
/// here: the frames endpoint's credential is its bearer token. Written out because CryptoKit does not exist on Linux.
public enum SHA1 {
    public static func hash(_ message: [UInt8]) -> [UInt8] {
        var h0: UInt32 = 0x6745_2301
        var h1: UInt32 = 0xEFCD_AB89
        var h2: UInt32 = 0x98BA_DCFE
        var h3: UInt32 = 0x1032_5476
        var h4: UInt32 = 0xC3D2_E1F0
        var data = message
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        let bitLength = UInt64(message.count) * 8
        for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8((bitLength >> UInt64(shift)) & 0xFF)) }
        func rotate(_ x: UInt32, _ n: UInt32) -> UInt32 { (x << n) | (x >> (32 - n)) }
        for chunk in stride(from: 0, to: data.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 80)
            for i in 0..<16 {
                let j = chunk + i * 4
                w[i] = UInt32(data[j]) << 24 | UInt32(data[j + 1]) << 16 | UInt32(data[j + 2]) << 8 | UInt32(data[j + 3])
            }
            for i in 16..<80 { w[i] = rotate(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1) }
            var a = h0, b = h1, c = h2, d = h3, e = h4
            for i in 0..<80 {
                let f: UInt32
                let k: UInt32
                switch i {
                case 0..<20: f = (b & c) | (~b & d); k = 0x5A82_7999
                case 20..<40: f = b ^ c ^ d; k = 0x6ED9_EBA1
                case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1B_BCDC
                default: f = b ^ c ^ d; k = 0xCA62_C1D6
                }
                let temp = rotate(a, 5) &+ f &+ e &+ k &+ w[i]
                e = d; d = c; c = rotate(b, 30); b = a; a = temp
            }
            h0 = h0 &+ a; h1 = h1 &+ b; h2 = h2 &+ c; h3 = h3 &+ d; h4 = h4 &+ e
        }
        var digest: [UInt8] = []
        for word in [h0, h1, h2, h3, h4] {
            digest.append(UInt8(word >> 24))
            digest.append(UInt8((word >> 16) & 0xFF))
            digest.append(UInt8((word >> 8) & 0xFF))
            digest.append(UInt8(word & 0xFF))
        }
        return digest
    }
}

/// WebSocket framing (RFC 6455) as the frames endpoint needs it: one server, text and binary messages out, small
/// control and text messages in.
public enum WebSocket {
    public static let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    public static func acceptKey(for clientKey: String) -> String {
        Data(SHA1.hash(Array((clientKey + guid).utf8))).base64EncodedString()
    }

    public enum Opcode: UInt8 {
        case continuation = 0x0
        case text = 0x1
        case binary = 0x2
        case close = 0x8
        case ping = 0x9
        case pong = 0xA
    }

    /// A frame from the server: unmasked, FIN set.
    public static func frame(_ opcode: Opcode, _ payload: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x80 | opcode.rawValue]
        switch payload.count {
        case 0..<126: out.append(UInt8(payload.count))
        case 126..<65536: out += [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        default:
            out.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8((UInt64(payload.count) >> UInt64(shift)) & 0xFF)) }
        }
        return out + payload
    }

    public static func text(_ string: String) -> [UInt8] { frame(.text, Array(string.utf8)) }

    public static func closeFrame(code: UInt16 = 1000) -> [UInt8] {
        frame(.close, [UInt8(code >> 8), UInt8(code & 0xFF)])
    }

    /// A frame from a client: masked, as RFC 6455 requires of clients. The tests' client uses it.
    public static func maskedFrame(_ opcode: Opcode, _ payload: [UInt8], mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]) -> [UInt8] {
        var out: [UInt8] = [0x80 | opcode.rawValue]
        switch payload.count {
        case 0..<126: out.append(0x80 | UInt8(payload.count))
        case 126..<65536: out += [UInt8(0xFE), UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        default:
            out.append(0xFF)
            for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8((UInt64(payload.count) >> UInt64(shift)) & 0xFF)) }
        }
        out += mask
        for (i, byte) in payload.enumerated() { out.append(byte ^ mask[i % 4]) }
        return out
    }

    public struct Message: Equatable {
        public var opcode: Opcode
        public var payload: [UInt8]
    }

    /// Reads whole messages from a byte source. A fragmented message is joined; a control frame is returned as it is.
    public struct Reader {
        private var buffer: [UInt8] = []
        private var fragments: [UInt8] = []
        private var fragmentOpcode: Opcode?
        private let limit: Int

        public init(limit: Int = 1 << 20) { self.limit = limit }

        public mutating func feed(_ bytes: [UInt8]) { buffer += bytes }

        /// The next complete message, nil when more bytes are needed. Throws on a frame that breaks the protocol or
        /// is larger than the limit (the caller closes the socket).
        public mutating func next() throws -> Message? {
            while true {
                guard buffer.count >= 2 else { return nil }
                let first = buffer[0], second = buffer[1]
                let fin = first & 0x80 != 0
                guard let opcode = Opcode(rawValue: first & 0x0F) else { throw WebSocketError.protocolViolation("unknown opcode") }
                let masked = second & 0x80 != 0
                var length = Int(second & 0x7F)
                var offset = 2
                if length == 126 {
                    guard buffer.count >= 4 else { return nil }
                    length = Int(buffer[2]) << 8 | Int(buffer[3])
                    offset = 4
                } else if length == 127 {
                    guard buffer.count >= 10 else { return nil }
                    var value: UInt64 = 0
                    for i in 2..<10 { value = value << 8 | UInt64(buffer[i]) }
                    guard value <= UInt64(limit) else { throw WebSocketError.tooLarge }
                    length = Int(value)
                    offset = 10
                }
                guard length <= limit else { throw WebSocketError.tooLarge }
                guard masked else { throw WebSocketError.protocolViolation("a client frame is not masked") }
                guard buffer.count >= offset + 4 + length else { return nil }
                let mask = Array(buffer[offset..<offset + 4])
                var payload = Array(buffer[offset + 4..<offset + 4 + length])
                for i in payload.indices { payload[i] ^= mask[i % 4] }
                buffer.removeFirst(offset + 4 + length)
                if opcode.rawValue >= 0x8 {
                    guard fin else { throw WebSocketError.protocolViolation("a fragmented control frame") }
                    return Message(opcode: opcode, payload: payload)
                }
                if opcode != .continuation { fragmentOpcode = opcode; fragments = [] }
                fragments += payload
                guard fragments.count <= limit else { throw WebSocketError.tooLarge }
                if fin, let kind = fragmentOpcode {
                    let message = Message(opcode: kind, payload: fragments)
                    fragments = []
                    fragmentOpcode = nil
                    return message
                }
            }
        }
    }

    /// Reads server frames (unmasked), for a client: the tests' and the conformance runner's.
    public struct ServerReader {
        private var buffer: [UInt8] = []
        public init() {}
        public mutating func feed(_ bytes: [UInt8]) { buffer += bytes }

        public mutating func next() throws -> Message? {
            guard buffer.count >= 2 else { return nil }
            guard let opcode = Opcode(rawValue: buffer[0] & 0x0F) else { throw WebSocketError.protocolViolation("unknown opcode") }
            guard buffer[1] & 0x80 == 0 else { throw WebSocketError.protocolViolation("a server frame is masked") }
            var length = Int(buffer[1] & 0x7F)
            var offset = 2
            if length == 126 {
                guard buffer.count >= 4 else { return nil }
                length = Int(buffer[2]) << 8 | Int(buffer[3])
                offset = 4
            } else if length == 127 {
                guard buffer.count >= 10 else { return nil }
                var value: UInt64 = 0
                for i in 2..<10 { value = value << 8 | UInt64(buffer[i]) }
                length = Int(value)
                offset = 10
            }
            guard buffer.count >= offset + length else { return nil }
            let payload = Array(buffer[offset..<offset + length])
            buffer.removeFirst(offset + length)
            return Message(opcode: opcode, payload: payload)
        }
    }
}

public enum WebSocketError: Error, Equatable {
    case protocolViolation(String)
    case tooLarge
}

/// The head of an HTTP/1.1 request: what the frames endpoint reads before the upgrade.
public struct HTTPRequestHead: Equatable {
    public var method: String
    public var path: String
    public var query: [String: String]
    /// Header names in lower case.
    public var headers: [String: String]

    /// Parses the bytes up to (not including) the blank line. Nil when it is not an HTTP request line.
    public static func parse(_ head: String) -> HTTPRequestHead? {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        let target = String(parts[1])
        let pieces = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var query: [String: String] = [:]
        if pieces.count == 2 {
            for pair in pieces[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                query[key] = kv.count == 2 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            }
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return HTTPRequestHead(method: String(parts[0]), path: String(pieces[0]), query: query, headers: headers)
    }
}

/// Compares two strings without stopping at the first difference, so the time does not tell how much matched.
public func constantTimeEquals(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    var difference: UInt8 = x.count == y.count ? 0 : 1
    for i in 0..<max(x.count, y.count) {
        difference |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)
    }
    return difference == 0
}
