import Foundation

/// `xcrun simctl --set <device set> ...`: the public, supported half of device control.
///
/// Every call carries `--set`, so it only ever sees the emulator's private device set. Nothing here opens
/// Simulator.app: `simctl boot` starts the simulator without a window, and no `open` is ever run.
public struct Simctl: Sendable {
    public static let xcodeHint =
        "Install Xcode, then run `sudo xcode-select -s /Applications/Xcode.app` and `xcodebuild -runFirstLaunch`."
    public static let licenseHint = "Accept the Xcode licence: run `sudo xcodebuild -license accept`."
    public static let runtimeHint =
        "Download an iOS Simulator runtime: `xcodebuild -downloadPlatform iOS` (or Xcode > Settings > Components)."

    public let runner: any CommandRunner
    /// The `xcrun` to run (`/usr/bin/xcrun`).
    public let xcrun: String
    public let deviceSet: URL

    public init(runner: any CommandRunner, xcrun: String, deviceSet: URL) {
        self.runner = runner
        self.xcrun = xcrun
        self.deviceSet = deviceSet
    }

    /// The full `simctl` argument list after `xcrun`.
    public func arguments(_ args: [String]) -> [String] {
        ["simctl", "--set", deviceSet.path] + args
    }

    /// Runs `simctl`. A non-zero exit becomes a `BackendError` unless `allowing` accepts the output.
    @discardableResult
    public func run(
        _ args: [String], timeout: TimeInterval = 120, udid: String? = nil,
        allowing: (CommandResult) -> Bool = { _ in false }
    ) async throws -> CommandResult {
        try FileManager.default.createDirectory(at: deviceSet, withIntermediateDirectories: true)
        let result = try await runner.run(xcrun, arguments: arguments(args), environment: nil, timeout: timeout)
        if result.exitCode == 0 || allowing(result) { return result }
        throw Simctl.error(for: result, command: args.first ?? "", udid: udid)
    }

    static func error(for result: CommandResult, command: String, udid: String?) -> BackendError {
        // A failed copy or paste can echo the supplied text or a partial read on either stream.
        if command == "pbcopy" || command == "pbpaste" {
            return .failed("simctl \(command) failed (exit \(result.exitCode)).")
        }
        let text = result.err + result.out
        let lower = text.lowercased()
        if result.exitCode == 127 || lower.contains("unable to find utility") || lower.contains("invalid active developer path") {
            return .unavailable("simctl is not available. \(xcodeHint)")
        }
        if lower.contains("license") && lower.contains("agree") { return .unavailable(licenseHint) }
        if let udid, lower.contains("invalid device") { return .unknownSimulator(udid) }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "exit \(result.exitCode)"
        var message = "simctl \(command) failed: \(firstLine)"
        if lower.contains("runtime"), lower.contains("unavailable") || lower.contains("not found") || lower.contains("invalid") {
            message += ". " + runtimeHint
        }
        return .failed(message)
    }

    // MARK: Lists

    public func runtimes() async throws -> [SimctlRuntime] {
        // CoreSimulator can take more than a minute to initialize a fresh
        // private set or mount a runtime after Xcode changes.
        let result = try await run(["list", "-j", "runtimes"], timeout: 180)
        return try SimctlParser.runtimes(result.stdout)
    }

    public func deviceTypes() async throws -> [SimctlDeviceType] {
        let result = try await run(["list", "-j", "devicetypes"], timeout: 180)
        return try SimctlParser.deviceTypes(result.stdout)
    }

    public func devices() async throws -> [SimctlDevice] {
        let result = try await run(["list", "-j", "devices"], timeout: 180)
        return try SimctlParser.devices(result.stdout)
    }

    public func device(_ udid: String) async throws -> SimctlDevice {
        guard let found = try await devices().first(where: { $0.udid.caseInsensitiveCompare(udid) == .orderedSame })
        else { throw BackendError.unknownSimulator(udid) }
        return found
    }

    // MARK: Device control

    public func create(name: String, deviceType: String, runtime: String) async throws -> String {
        let result = try await run(["create", name, deviceType, runtime], timeout: 120)
        let udid = result.out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: udid) != nil else {
            throw BackendError.failed("simctl create printed no UDID: \(udid.prefix(200))")
        }
        return udid
    }

    /// `simctl boot`: headless, returns when the boot was started. Already booted is fine.
    public func boot(_ udid: String) async throws {
        try await run(["boot", udid], timeout: 120, udid: udid) { $0.err.contains("current state: Booted") }
    }

    /// `simctl bootstatus`: blocks until the boot has finished (data migration included) or the timeout passes.
    public func bootstatus(_ udid: String, timeout: TimeInterval) async throws {
        try await run(["bootstatus", udid], timeout: timeout, udid: udid)
    }

    public func shutdown(_ udid: String) async throws {
        try await run(["shutdown", udid], timeout: 120, udid: udid) { $0.err.contains("current state: Shutdown") }
    }

    public func erase(_ udid: String) async throws {
        try await run(["erase", udid], timeout: 180, udid: udid)
    }

    public func delete(_ udid: String) async throws {
        try await run(["delete", udid], timeout: 120, udid: udid)
    }

    /// `simctl rename`: works while the simulator is booted.
    public func rename(_ udid: String, name: String) async throws {
        try await run(["rename", udid, name], timeout: 60, udid: udid)
    }

    /// `simctl clone`: the simulator must be shut down. Prints the copy's UDID.
    public func clone(_ udid: String, name: String) async throws -> String {
        let result = try await run(["clone", udid, name], timeout: 600, udid: udid)
        let copy = result.out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: copy) != nil else {
            throw BackendError.failed("simctl clone printed no UDID: \(copy.prefix(200))")
        }
        return copy
    }

    // MARK: Apps

    public func install(app: URL, udid: String) async throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: app.path, isDirectory: &isDirectory), isDirectory.boolValue,
            app.pathExtension == "app"
        else { throw BackendError.failed("\(app.path) is not an .app bundle") }
        try await run(["install", udid, app.path], timeout: 180, udid: udid)
    }

    public func launch(bundleID: String, udid: String) async throws {
        try BundleIdentifier.validate(bundleID)
        // The first launch of a freshly installed app can still be waiting
        // for system services after a cold boot. Give it the install budget
        // and avoid issuing a duplicate launch.
        try await run(["launch", udid, bundleID], timeout: 180, udid: udid)
    }

    public func terminate(bundleID: String, udid: String) async throws {
        try BundleIdentifier.validate(bundleID)
        try await run(["terminate", udid, bundleID], timeout: 60, udid: udid)
    }

    /// Whether SpringBoard is running, from the simulator's own launchd.
    /// Puts `text` on the simulator's pasteboard (`simctl pbcopy` reads it from standard input). The text goes through
    /// a private temporary file, never the command line or the environment, and the file is removed at once.
    public func pasteboardCopy(_ udid: String, text: String) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ios-emulator-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        else { throw BackendError.failed("cannot write a temporary file for the pasteboard") }
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.createDirectory(at: deviceSet, withIntermediateDirectories: true)
        let script = "\"$0\" simctl --set \"$1\" pbcopy \"$2\" < \"$3\""
        let result = try await runner.run(
            "/bin/sh", arguments: ["-c", script, xcrun, deviceSet.path, udid, file.path], environment: nil, timeout: 30)
        if result.exitCode != 0 { throw Simctl.error(for: result, command: "pbcopy", udid: udid) }
    }

    public func springBoardIsUp(_ udid: String) async throws -> Bool {
        // A cold device can report Booted before launchd responds. DeviceManager
        // polls until its readiness deadline. Never infer readiness from a timeout.
        do {
            let result = try await run(["spawn", udid, "launchctl", "list"], timeout: 30, udid: udid) { _ in true }
            return result.exitCode == 0 && result.out.lowercased().contains("com.apple.springboard")
        } catch BackendError.failed {
            // CommandRunner reports a timed-out process as failed. A missing
            // executable or developer tool remains an unavailable error.
            return false
        }
    }

    /// The screen through `simctl io screenshot`: public and slow (a few frames a second). The fallback when the
    /// private bridge is unavailable.
    public func screenshot(_ udid: String, format: FrameFormat) async throws -> Frame {
        let result = try await run(["io", udid, "screenshot", "--type=\(format.rawValue)", "-"], timeout: 30, udid: udid)
        guard !result.stdout.isEmpty, let size = ImageSize.read(result.stdout) else {
            throw BackendError.failed("simctl io screenshot returned no image")
        }
        return Frame(data: result.stdout, format: format, width: size.width, height: size.height)
    }
}

public enum BundleIdentifier {
    /// A reverse-DNS bundle identifier. Checked because it is passed to `simctl` as an argument.
    public static func validate(_ id: String) throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard !id.isEmpty, id.count <= 255, !id.hasPrefix("-"),
            id.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { throw BackendError.failed("\(id.prefix(80)) is not a bundle identifier") }
    }
}

// MARK: - Parsing `simctl list -j`

public struct SimctlRuntime: Equatable, Sendable {
    public var identifier: String
    public var version: String
    public var name: String
    public var isAvailable: Bool
    public var isIOS: Bool
}

public struct SimctlDeviceType: Equatable, Sendable {
    public var identifier: String
    public var name: String
    public var family: DeviceFamily?
}

public struct SimctlDevice: Equatable, Sendable {
    public var udid: String
    public var name: String
    public var state: String
    public var runtimeIdentifier: String
    public var isAvailable: Bool
}

public enum SimctlParser {
    private struct Runtimes: Decodable {
        struct Item: Decodable {
            var identifier: String
            var version: String?
            var name: String?
            var platform: String?
            var isAvailable: Bool?
        }
        var runtimes: [Item]
    }

    private struct DeviceTypes: Decodable {
        struct Item: Decodable {
            var identifier: String
            var name: String
            var productFamily: String?
        }
        var devicetypes: [Item]
    }

    private struct Devices: Decodable {
        struct Item: Decodable {
            var udid: String
            var name: String
            var state: String
            var isAvailable: Bool?
        }
        var devices: [String: [Item]]
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data, _ what: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw BackendError.failed("simctl list \(what) returned something unexpected: \(error)")
        }
    }

    public static func runtimes(_ data: Data) throws -> [SimctlRuntime] {
        try decode(Runtimes.self, data, "runtimes").runtimes.map { item in
            let isIOS: Bool
            if let platform = item.platform { isIOS = platform == "iOS" } else {
                isIOS = item.identifier.contains(".iOS-") || (item.name ?? "").hasPrefix("iOS ")
            }
            return SimctlRuntime(
                identifier: item.identifier, version: item.version ?? "", name: item.name ?? item.identifier,
                isAvailable: item.isAvailable ?? true, isIOS: isIOS)
        }
    }

    public static func deviceTypes(_ data: Data) throws -> [SimctlDeviceType] {
        try decode(DeviceTypes.self, data, "devicetypes").devicetypes.map { item in
            let family: DeviceFamily?
            switch item.productFamily ?? (item.name.hasPrefix("iPad") ? "iPad" : item.name.hasPrefix("iPhone") ? "iPhone" : "") {
            case "iPhone": family = .phone
            case "iPad": family = .pad
            default: family = nil
            }
            return SimctlDeviceType(identifier: item.identifier, name: item.name, family: family)
        }
    }

    public static func devices(_ data: Data) throws -> [SimctlDevice] {
        try decode(Devices.self, data, "devices").devices.flatMap { runtime, items in
            items.map {
                SimctlDevice(
                    udid: $0.udid, name: $0.name, state: $0.state, runtimeIdentifier: runtime,
                    isAvailable: $0.isAvailable ?? true)
            }
        }
    }

    /// The numeric parts of a version, to sort runtimes.
    public static func versionKey(_ version: String) -> [Int] {
        var out: [Int] = []
        for part in version.split(whereSeparator: { $0 == "." || $0 == "-" }) {
            guard let n = Int(part) else { break }
            out.append(n)
        }
        return out
    }

    public static func newestFirst(_ a: SimctlRuntime, _ b: SimctlRuntime) -> Bool {
        let (x, y) = (versionKey(a.version), versionKey(b.version))
        for i in 0..<max(x.count, y.count) {
            let (p, q) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if p != q { return p > q }
        }
        return a.identifier < b.identifier
    }
}
