import Foundation

/// An error answer: `code` is one of `devicelab-emu/1`'s ("Error codes"), `details` an object with facts about it.
public struct EmuError: Error, Equatable {
    public var code: String
    public var message: String
    public var details: JSONValue?

    public init(_ code: String, _ message: String, details: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.details = details
    }

    public static func badParams(_ message: String) -> EmuError { EmuError("bad_params", message) }
    public static func notFound(_ message: String) -> EmuError { EmuError("not_found", message) }
    public static func failed(_ message: String) -> EmuError { EmuError("failed", message) }
    public static func unsupported(_ message: String) -> EmuError { EmuError("unsupported", message) }
    public static func invalidState(_ state: String, _ message: String) -> EmuError {
        EmuError("invalid_state", message, details: ["state": .string(state)])
    }

    var json: JSONValue {
        var error: [String: JSONValue] = ["code": .string(code), "message": .string(message)]
        if let details { error["details"] = details }
        return .object(error)
    }
}

/// A request's `params`, read the way the protocol reads them: a value of the wrong type is `bad_params`.
struct Params {
    let object: [String: JSONValue]

    init(_ object: [String: JSONValue] = [:]) { self.object = object }

    func string(_ key: String) throws -> String {
        guard let value = object[key], case let .string(text) = value else {
            throw EmuError.badParams("\(key) must be a string.")
        }
        return text
    }

    func optionalString(_ key: String) throws -> String? {
        guard let value = object[key], value != .null else { return nil }
        guard case let .string(text) = value else { throw EmuError.badParams("\(key) must be a string.") }
        return text
    }

    /// A whole number: not a boolean, not a number with a fraction.
    func int(_ key: String) throws -> Int {
        guard let value = object[key], let number = Params.integer(value) else {
            throw EmuError.badParams("\(key) must be a whole number.")
        }
        return number
    }

    func optionalInt(_ key: String) throws -> Int? {
        guard let value = object[key], value != .null else { return nil }
        guard let number = Params.integer(value) else { throw EmuError.badParams("\(key) must be a whole number.") }
        return number
    }

    func optionalBool(_ key: String) throws -> Bool? {
        guard let value = object[key], value != .null else { return nil }
        guard case let .bool(flag) = value else { throw EmuError.badParams("\(key) must be true or false.") }
        return flag
    }

    func number(_ key: String) throws -> Double {
        guard let value = object[key], let number = value.doubleValue else {
            throw EmuError.badParams("\(key) must be a number.")
        }
        return number
    }

    func optionalNumber(_ key: String) throws -> Double? {
        guard let value = object[key], value != .null else { return nil }
        guard let number = value.doubleValue else { throw EmuError.badParams("\(key) must be a number.") }
        return number
    }

    func object(_ key: String) throws -> Params {
        guard let value = object[key], case let .object(inner) = value else {
            throw EmuError.badParams("\(key) must be an object.")
        }
        return Params(inner)
    }

    func optionalObject(_ key: String) throws -> Params? {
        guard let value = object[key], value != .null else { return nil }
        guard case let .object(inner) = value else { throw EmuError.badParams("\(key) must be an object.") }
        return Params(inner)
    }

    func has(_ key: String) -> Bool { object[key] != nil && object[key] != JSONValue.null }

    func stringList(_ key: String) throws -> [String]? {
        guard let value = object[key], value != .null else { return nil }
        guard case let .array(items) = value else { throw EmuError.badParams("\(key) must be a list.") }
        return try items.map {
            guard case let .string(text) = $0 else { throw EmuError.badParams("\(key) must be a list of strings.") }
            return text
        }
    }

    static func integer(_ value: JSONValue) -> Int? {
        switch value {
        case .int(let number): return number
        case .double(let number) where number.rounded() == number && abs(number) < 9.0e15: return Int(number)
        default: return nil
        }
    }
}

/// RFC 3339 timestamps in UTC with microseconds, the form `logs` uses, and a parser for `since`.
public enum RFC3339 {
    /// "2026-12-14T10:02:03.123456Z" for microseconds since the Unix epoch.
    public static func format(microseconds: Int64) -> String {
        var seconds = microseconds / 1_000_000
        var micro = microseconds % 1_000_000
        if micro < 0 { micro += 1_000_000; seconds -= 1 }
        let days = Int(floorDiv(seconds, 86_400))
        let rest = Int(seconds - Int64(days) * 86_400)
        let (year, month, day) = civil(fromDays: days)
        return String(
            format: "%04ld-%02ld-%02ldT%02ld:%02ld:%02ld.%06ldZ", year, month, day, rest / 3600, rest % 3600 / 60, rest % 60, Int(micro))
    }

    /// Microseconds since the epoch, or nil when `text` is not RFC 3339 (a date and a time with an offset or Z).
    public static func parse(_ text: String) -> Int64? {
        let scalars = Array(text.utf8)
        var i = 0
        func digits(_ count: Int) -> Int? {
            guard i + count <= scalars.count else { return nil }
            var value = 0
            for k in 0..<count {
                let c = scalars[i + k]
                guard c >= 48, c <= 57 else { return nil }
                value = value * 10 + Int(c - 48)
            }
            i += count
            return value
        }
        func expect(_ options: [UInt8]) -> Bool {
            guard i < scalars.count, options.contains(scalars[i]) else { return false }
            i += 1
            return true
        }
        guard let year = digits(4), expect([45]), let month = digits(2), expect([45]), let day = digits(2),
            expect([84, 116, 32]), let hour = digits(2), expect([58]), let minute = digits(2), expect([58]),
            let second = digits(2)
        else { return nil }
        var micro = 0
        if i < scalars.count, scalars[i] == 46 {
            i += 1
            var count = 0
            while i < scalars.count, scalars[i] >= 48, scalars[i] <= 57 {
                if count < 6 { micro = micro * 10 + Int(scalars[i] - 48) }
                count += 1
                i += 1
            }
            guard count > 0 else { return nil }
            if count < 6 { for _ in count..<6 { micro *= 10 } }
        }
        var offset = 0
        if expect([90, 122]) {
            offset = 0
        } else if i < scalars.count, scalars[i] == 43 || scalars[i] == 45 {
            let sign = scalars[i] == 45 ? -1 : 1
            i += 1
            guard let oh = digits(2), expect([58]), let om = digits(2), oh < 24, om < 60 else { return nil }
            offset = sign * (oh * 3600 + om * 60)
        } else {
            return nil
        }
        guard i == scalars.count, (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second <= 60
        else { return nil }
        let days = daysFromCivil(year: year, month: month, day: day)
        let seconds = Int64(days) * 86_400 + Int64(hour * 3600 + minute * 60 + min(second, 59)) - Int64(offset)
        return seconds * 1_000_000 + Int64(micro)
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    // Howard Hinnant's civil-date algorithms.
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civil(fromDays days: Int) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? y + 1 : y, m, d)
    }
}

/// The emulator's logs, and one per device: the last lines of each, oldest first (`logs`). Nothing secret is kept:
/// every secret the server knows is replaced by `***` before a line is stored.
public final class EmulatorLogs: @unchecked Sendable {
    public struct Entry: Equatable, Sendable {
        public var microseconds: Int64
        public var level: String
        public var source: String
        public var device: String?
        public var message: String

        var json: JSONValue {
            .object([
                "ts": .string(RFC3339.format(microseconds: microseconds)), "level": .string(level),
                "source": .string(source), "device": device.map(JSONValue.string) ?? .null,
                "message": .string(message),
            ])
        }
    }

    public static let keep = 1000

    private let lock = NSLock()
    private var logs: [String: [Entry]] = [:]
    private var lastMicroseconds: [String: Int64] = [:]
    private var secrets: Set<String> = []
    private let mirrorToStandardError: Bool
    private let clock: @Sendable () -> Int64

    public init(
        mirrorToStandardError: Bool = false,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000_000) }
    ) {
        self.mirrorToStandardError = mirrorToStandardError
        self.clock = clock
    }

    /// From now on `text` is replaced by `***` in every line.
    public func hide(_ text: String) {
        guard text.count >= 8 else { return }
        lock.lock(); secrets.insert(text); lock.unlock()
    }

    public func redact(_ text: String) -> String {
        lock.lock(); let known = secrets; lock.unlock()
        var out = text
        for secret in known { out = out.replacingOccurrences(of: secret, with: "***") }
        return out
    }

    public func append(_ message: String, level: String = "info", source: String = "emulator", device: String? = nil) {
        let key = device ?? ""
        let clean = redact(message)
        lock.lock()
        var micro = clock()
        if let last = lastMicroseconds[key], micro <= last { micro = last + 1 }
        lastMicroseconds[key] = micro
        var lines = logs[key] ?? []
        lines.append(Entry(microseconds: micro, level: level, source: source, device: device, message: clean))
        if lines.count > EmulatorLogs.keep * 2 { lines.removeFirst(lines.count - EmulatorLogs.keep) }
        logs[key] = lines
        lock.unlock()
        if mirrorToStandardError, level != "debug" {
            FileHandle.standardError.write(Data("ios-emulator: [\(level)] \(device.map { "\($0): " } ?? "")\(clean)\n".utf8))
        }
    }

    /// The lines after `since`, at most `limit`, and whether more were left out.
    public func read(device: String?, since: Int64?, limit: Int) -> (entries: [Entry], more: Bool) {
        lock.lock(); defer { lock.unlock() }
        var lines = logs[device ?? ""] ?? []
        if lines.count > EmulatorLogs.keep { lines = Array(lines.suffix(EmulatorLogs.keep)) }
        if let since { lines = lines.filter { $0.microseconds > since } }
        return (Array(lines.prefix(limit)), lines.count > limit)
    }

    /// A deleted device's lines go with it.
    public func drop(device: String) {
        lock.lock(); logs[device] = nil; lastMicroseconds[device] = nil; lock.unlock()
    }
}

/// A fresh random token: 192 bits, URL-safe, for a frames endpoint (never the control token or the guest token).
func randomToken() -> String {
    RunnerToken.make()
}
