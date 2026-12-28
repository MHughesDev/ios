import EmulatorCore
import Foundation

/// A scripted fake `xcrun` (Fixtures/fake-xcrun) with its own state directory. The backend runs it through the real
/// `SystemCommandRunner`, so the real process code is tested on Linux CI.
final class FakeXcrun {
    let directory: URL
    /// The executable the backend runs as `xcrun`: a wrapper that points the fake at this instance's directory.
    let executable: String

    init() throws {
        directory = try Fixtures.temporaryDirectory()
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/fake-xcrun").path
        let wrapper = directory.appendingPathComponent("xcrun")
        let text = "#!/bin/sh\nFAKE_XCRUN_DIR='\(directory.path)' exec '\(script)' \"$@\"\n"
        _ = FileManager.default.createFile(atPath: wrapper.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o755])
        executable = wrapper.path
    }

    func set(_ knob: String, _ value: String) throws {
        let config = directory.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try Data(value.utf8).write(to: config.appendingPathComponent(knob))
    }

    /// Every call so far, as argument lists (after `xcrun`).
    var calls: [[String]] {
        guard let text = try? String(contentsOf: directory.appendingPathComponent("log"), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).dropLast().map(String.init) }
    }

    /// The simctl subcommands run so far, such as `["create", "boot"]`.
    var simctlCommands: [String] {
        calls.compactMap { $0.first == "simctl" && $0.count > 3 ? $0[3] : nil }
    }

    var setPathsSeen: Set<String> {
        Set(calls.compactMap { $0.first == "simctl" && $0.count > 2 && $0[1] == "--set" ? $0[2] : nil })
    }
}

/// A probe the test controls.
final class FakeProbe: RunnerProbe, @unchecked Sendable {
    private let lock = NSLock()
    private var answering = false
    private var seen: [RunnerEndpoint] = []

    func setAnswering(_ value: Bool) { lock.lock(); answering = value; lock.unlock() }
    var endpoints: [RunnerEndpoint] { lock.lock(); defer { lock.unlock() }; return seen }

    private func record(_ endpoint: RunnerEndpoint) -> Bool {
        lock.lock(); defer { lock.unlock() }
        seen.append(endpoint)
        return answering
    }

    func isAnswering(_ endpoint: RunnerEndpoint) async -> Bool { record(endpoint) }
}

final class FakeIO: SimulatorIOProvider, SimulatorIOSession, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    var events: [String] { lock.lock(); defer { lock.unlock() }; return log }
    var opened: [String] { events.filter { $0.hasPrefix("open ") } }

    private func add(_ text: String) { lock.lock(); log.append(text); lock.unlock() }

    func openSession(deviceSet: URL, udid: String, xcode: XcodeVersion?) throws -> any SimulatorIOSession {
        add("open \(udid) \(deviceSet.path)")
        return self
    }

    func frame(_ request: FrameRequest) throws -> Frame {
        add("frame \(request.format.rawValue)")
        return Frame(data: Data([1, 2, 3]), format: request.format, width: 1179, height: 2556)
    }

    func touch(phase: TouchPhase, x: Double, y: Double) throws { add("touch \(phase.rawValue) \(x) \(y)") }
    func key(usage: UInt32, down: Bool) throws { add("key \(usage) \(down)") }
    func button(_ button: HardwareButton, down: Bool) throws { add("button \(button.rawValue) \(down)") }

    /// A bridge that can turn the simulator and send several fingers; off, it behaves as the real one does today.
    var supportsOrientationAndMultiTouch = false

    func setOrientation(_ orientation: PhoneOrientation) throws {
        guard supportsOrientationAndMultiTouch else { throw BackendError.unavailable(DeviceGaps.orientation) }
        add("orientation \(orientation.quarterTurns)")
    }

    func touches(phase: TouchPhase, points: [PhonePoint]) throws {
        guard supportsOrientationAndMultiTouch else { throw BackendError.unavailable(DeviceGaps.multiTouch) }
        add("touches \(phase.rawValue) " + points.map { "\($0.x),\($0.y)" }.joined(separator: " "))
    }
}

enum RunnerFixture {
    /// An unpacked runner archive: manifest, a format-1 `.xctestrun` and two `.app` directories.
    static func make(in directory: URL? = nil, version: String = "0.1.0", protocolName: String = "devicelab-guest/1") throws -> URL {
        let root = try directory ?? Fixtures.temporaryDirectory().appendingPathComponent("devicelab-ios-runner-\(version)-iphonesimulator")
        let products = root.appendingPathComponent("Release-iphonesimulator", isDirectory: true)
        for app in ["RunnerUITests-Runner.app", "RunnerHost.app"] {
            try FileManager.default.createDirectory(at: products.appendingPathComponent(app), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(
            at: products.appendingPathComponent("RunnerUITests-Runner.app/PlugIns/RunnerUITests.xctest"),
            withIntermediateDirectories: true)
        let manifest = """
            {"name":"devicelab-ios-runner","version":"\(version)","protocol":"\(protocolName)","platform":"iphonesimulator",
             "min_ios":"17.0","xctestrun":"DeviceLabRunner.xctestrun","test":"RunnerUITests/DeviceLabRunnerTests/testServe"}
            """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("manifest.json"))
        let xctestrun = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>RunnerUITests</key><dict>
                <key>TestHostPath</key><string>__TESTROOT__/Release-iphonesimulator/RunnerUITests-Runner.app</string>
                <key>EnvironmentVariables</key><dict><key>KEEP</key><string>1</string></dict>
              </dict>
              <key>__xctestrun_metadata__</key><dict><key>FormatVersion</key><integer>1</integer></dict>
            </dict></plist>
            """
        try Data(xctestrun.utf8).write(to: root.appendingPathComponent("DeviceLabRunner.xctestrun"))
        return root
    }
}
