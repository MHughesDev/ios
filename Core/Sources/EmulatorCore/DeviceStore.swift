import Foundation

/// Device records on disk: one JSON file per device in a per-user directory.
///
/// - macOS: `~/Library/Application Support/iOS Emulator/Devices`
/// - elsewhere (tests, CI): `$XDG_DATA_HOME/ios-emulator/devices`, or `~/.local/share/ios-emulator/devices`
/// - `IOS_EMULATOR_HOME`, when set, replaces the base directory on any OS (`$IOS_EMULATOR_HOME/Devices`).
public struct DeviceStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The store in the user's default directory.
    public static func userDefault(environment: [String: String] = ProcessInfo.processInfo.environment) -> DeviceStore {
        DeviceStore(directory: defaultDirectory(environment: environment))
    }

    public static func defaultDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        EmulatorPaths.current(environment: environment).devices
    }

    private func file(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString.lowercased()).json")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Writes the record atomically, creating the directory (mode 0700) if needed.
    public func save(_ record: DeviceRecord) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try Self.encoder.encode(record)
        try data.write(to: file(for: record.id), options: .atomic)
    }

    public func load(id: UUID) throws -> DeviceRecord? {
        let url = file(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Self.decoder.decode(DeviceRecord.self, from: Data(contentsOf: url))
    }

    /// Every readable record, oldest first. A file that does not decode is skipped, not fatal.
    public func list() throws -> [DeviceRecord] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        return names.filter { $0.hasSuffix(".json") }.compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? Self.decoder.decode(DeviceRecord.self, from: data)
        }.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    public func remove(id: UUID) throws {
        for url in [file(for: id), tokenFile(for: id)] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: The guest token

    private func tokenFile(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString.lowercased()).guest-token")
    }

    /// Keeps the device's guest token (`devicelab-emu/1`, "The guest token") apart from its record, in a file only the
    /// user can read. It is never part of a record, a result, an event or a log line.
    public func saveGuestToken(_ token: String, id: UUID) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = tokenFile(for: id)
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
    }

    public func guestToken(id: UUID) -> String? {
        guard let data = try? Data(contentsOf: tokenFile(for: id)) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
