import EmulatorCore
import Foundation

/// A simulator backend with no simulator, for the conformance vectors and the protocol tests: it keeps devices in
/// memory, takes a moment to boot and shut down (as a real one does, so a `stop` can arrive while a device is still
/// `starting`), draws a JPEG of its screen's size, records input, and runs a loopback runner that speaks
/// `devicelab-guest/1` over HTTP and accepts only the guest token the device was booted with.
actor FakeEmulatorBackend: SimulatorBackend {
    enum Call: Equatable {
        case touch(TouchPhase, Double, Double)
        case key(UInt32, Bool)
        case button(HardwareButton, Bool)
        case pasteboard(String)
        case boot(String?)
        case control(String)
    }

    static let catalog = BackendCatalog(
        models: ModelProfile.all.map { DeviceModel(identifier: $0.deviceTypeIdentifier, name: $0.name, family: $0.kind == "phone" ? .phone : .pad) },
        runtimes: [
            Runtime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-18-4", version: "18.4"),
            Runtime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-17-5", version: "17.5"),
        ])

    private(set) var calls: [Call] = []
    private var specs: [String: DeviceSpec] = [:]
    private var booted: Set<String> = []
    private var runners: [String: FakeRunner] = [:]
    private var counter = 0
    private var pasteboards: [String: String] = [:]
    private let delay: UInt64

    init(delayMilliseconds: Int = 30) {
        delay = UInt64(delayMilliseconds) * 1_000_000
    }

    func catalog() async throws -> BackendCatalog { Self.catalog }

    func create(name: String, spec: DeviceSpec) async throws -> String {
        counter += 1
        let udid = String(format: "00000000-0000-0000-0000-%012d", counter)
        specs[udid] = spec
        return udid
    }

    func boot(udid: String, guestToken: String?) async throws {
        try check(udid)
        calls.append(.boot(guestToken))
        try await Task.sleep(nanoseconds: delay)
        booted.insert(udid)
        if let guestToken, runners[udid] == nil { runners[udid] = try FakeRunner(token: guestToken) }
    }

    func shutdown(udid: String) async throws {
        try check(udid)
        try await Task.sleep(nanoseconds: delay)
        booted.remove(udid)
        runners.removeValue(forKey: udid)?.close()
    }

    func erase(udid: String) async throws {
        try check(udid)
        pasteboards[udid] = nil
    }

    func delete(udid: String) async throws {
        try check(udid)
        specs[udid] = nil
        pasteboards[udid] = nil
        booted.remove(udid)
        runners.removeValue(forKey: udid)?.close()
    }

    func rename(udid: String, name: String) async throws { try check(udid) }

    func clone(udid: String, name: String) async throws -> String {
        try check(udid)
        guard !booted.contains(udid) else { throw BackendError.failed("simctl clone failed: current state: Booted") }
        counter += 1
        let copy = String(format: "00000000-0000-0000-0000-%012d", counter)
        specs[copy] = specs[udid]
        return copy
    }

    func readiness(udid: String) async throws -> Readiness {
        try check(udid)
        return Readiness(stage: booted.contains(udid) ? .springBoard : .notBooted)
    }

    func install(app: URL, udid: String) async throws { try check(udid) }
    func launch(bundleID: String, udid: String) async throws { try check(udid) }
    func terminate(bundleID: String, udid: String) async throws { try check(udid) }

    func frame(udid: String, request: FrameRequest) async throws -> Frame {
        try check(udid)
        guard booted.contains(udid), let spec = specs[udid] else { throw BackendError.failed("the simulator is not booted") }
        return Frame(
            data: FakeJPEG.make(width: spec.display.widthPixels, height: spec.display.heightPixels), format: .jpeg,
            width: spec.display.widthPixels, height: spec.display.heightPixels)
    }

    func touch(udid: String, phase: TouchPhase, x: Double, y: Double) async throws {
        try check(udid)
        calls.append(.touch(phase, x, y))
    }

    func key(udid: String, usage: UInt32, down: Bool) async throws {
        try check(udid)
        calls.append(.key(usage, down))
    }

    func button(udid: String, button: HardwareButton, down: Bool) async throws {
        try check(udid)
        calls.append(.button(button, down))
    }

    func pasteboard(udid: String, text: String) async throws {
        try check(udid)
        calls.append(.pasteboard(text))
        pasteboards[udid] = text
    }

    private var onRead: (@Sendable () async throws -> Void)?

    func duringNextClipboardRead(_ action: @escaping @Sendable () async throws -> Void) {
        onRead = action
    }

    func pasteboardText(udid: String) async throws -> String? {
        try check(udid)
        let value = pasteboards[udid]
        let action = onRead
        onRead = nil
        try await action?()
        return value
    }

    // The extended controls: recorded as text. The apps that are installed are the system's (com.apple.*).

    private func control(_ udid: String, _ text: String) throws {
        try check(udid)
        calls.append(.control(text))
    }

    private func requireInstalled(_ bundleID: String) throws {
        guard bundleID.hasPrefix("com.apple.") else { throw BackendError.failed("\(bundleID) is not installed on this device") }
    }

    func setLocation(udid: String, _ point: Coordinate) async throws { try control(udid, "location \(point.simctlText)") }
    func playRoute(udid: String, _ route: Route) async throws { try control(udid, "route \(route.waypoints.count) \(route.speed)") }
    func clearLocation(udid: String) async throws { try control(udid, "location clear") }
    func setAppearance(udid: String, _ appearance: Appearance) async throws { try control(udid, "appearance \(appearance.rawValue)") }
    func setIncreasedContrast(udid: String, _ enabled: Bool) async throws { try control(udid, "contrast \(enabled)") }
    func overrideStatusBar(udid: String, _ override: StatusBarOverride) async throws {
        try control(udid, "status_bar " + override.arguments.joined(separator: " "))
    }
    func clearStatusBar(udid: String) async throws { try control(udid, "status_bar clear") }
    func pushNotification(udid: String, bundleID: String, payload: Data) async throws {
        try check(udid)
        try requireInstalled(bundleID)
        try control(udid, "push \(bundleID) \(String(decoding: payload, as: UTF8.self))")
    }
    func setPermission(udid: String, bundleID: String, service: PrivacyService, action: PrivacyAction) async throws {
        try check(udid)
        try requireInstalled(bundleID)
        try control(udid, "privacy \(action.rawValue) \(service.rawValue) \(bundleID)")
    }
    func biometric(udid: String, kind: BiometricKind, action: BiometricAction) async throws {
        try control(udid, "biometric \(kind.rawValue) \(action.rawValue)")
    }
    func openURL(udid: String, url: String) async throws { try control(udid, "openurl \(url)") }
    func shake(udid: String) async throws { try control(udid, "shake") }
    func setOrientation(udid: String, _ orientation: PhoneOrientation) async throws {
        throw BackendError.unavailable(DeviceGaps.orientation)
    }
    func multiTouch(udid: String, phase: TouchPhase, points: [PhonePoint]) async throws {
        throw BackendError.unavailable(DeviceGaps.multiTouch)
    }

    func runnerEndpoint(udid: String) async -> RunnerEndpoint? {
        runners[udid].map { RunnerEndpoint(port: $0.port, token: $0.token) }
    }

    private func check(_ udid: String) throws {
        guard specs[udid] != nil else { throw BackendError.unknownSimulator(udid) }
    }
}

/// The smallest thing that reads as a JPEG picture of a size: start of image, a comment, a frame header, end of image.
enum FakeJPEG {
    static func make(width: Int, height: Int) -> Data {
        var bytes: [UInt8] = [0xFF, 0xD8]
        bytes += [0xFF, 0xFE, 0x00, 0x12] + Array("fake-jpeg-screen".utf8)
        bytes += [0xFF, 0xC0, 0x00, 0x0B, 0x08, UInt8(height >> 8), UInt8(height & 0xFF), UInt8(width >> 8), UInt8(width & 0xFF), 0x01, 0x01, 0x11, 0x00]
        bytes += [0xFF, 0xD9]
        return Data(bytes)
    }
}

/// A runner for one device: `POST /rpc` with `Authorization: Bearer <guest token>`, answering `hello` and `health` of
/// `devicelab-guest/1`. Keep-alive, as DeviceLab's client holds its connection.
final class FakeRunner: @unchecked Sendable {
    let token: String
    let listener: TCPListener
    var port: Int { listener.port }

    init(token: String) throws {
        self.token = token
        listener = try TCPListener()
        let expected = token
        listener.serve(name: "fake-runner") { stream in FakeRunner.serve(stream, token: expected) }
    }

    func close() { listener.close() }

    private static func serve(_ stream: TCPStream, token: String) {
        var buffer: [UInt8] = []
        while true {
            while buffer.firstRange(of: [13, 10, 13, 10]) == nil {
                let chunk = stream.read()
                if chunk.isEmpty { return stream.close() }
                buffer += chunk
            }
            let range = buffer.firstRange(of: [13, 10, 13, 10])!
            let head = String(decoding: buffer[0..<range.lowerBound], as: UTF8.self)
            var headers: [String: String] = [:]
            for line in head.components(separatedBy: "\r\n").dropFirst() {
                if let colon = line.firstIndex(of: ":") {
                    headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
            let length = Int(headers["content-length"] ?? "0") ?? 0
            while buffer.count < range.upperBound + length {
                let chunk = stream.read()
                if chunk.isEmpty { return stream.close() }
                buffer += chunk
            }
            let body = Data(buffer[range.upperBound..<range.upperBound + length])
            buffer.removeFirst(range.upperBound + length)
            var status = "200 OK"
            var answer: JSONValue = .null
            if headers["authorization"] != "Bearer \(token)" {
                status = "401 Unauthorized"
                answer = ["id": .null, "error": ["code": "unauthorized", "message": "Wrong token."]]
            } else if case let .object(request)? = try? JSONDecoder().decode(JSONValue.self, from: body) {
                let id = request["id"] ?? .null
                switch request["method"] {
                case .string("hello")?:
                    answer = ["id": id, "result": [
                        "protocol": "devicelab-guest/1", "guest": ["name": "devicelab-ios-runner", "version": "0.0.0"],
                        "capabilities": [],
                    ]]
                case .string("health")?:
                    answer = ["id": id, "result": ["ok": true]]
                default:
                    answer = ["id": id, "error": ["code": "unknown_method", "message": "Not served by the fake runner."]]
                }
            }
            let payload = [UInt8](answer.encoded())
            let response = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\n\r\n"
            if !stream.write(Array(response.utf8) + payload) { return stream.close() }
        }
    }
}
