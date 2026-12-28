import Foundation

/// The extended controls as `simctl` calls (IOS-E5). Each is one public, supported command except the biometric ones,
/// which run `notifyutil` inside the simulator (`BiometricNotifications`).
extension Simctl {
    // MARK: Location

    /// `simctl location <udid> set <lat>,<lon>`. simctl takes no altitude or accuracy.
    public func setLocation(_ udid: String, _ point: Coordinate) async throws {
        guard point.isValid else { throw BackendError.failed("\(point.latitude),\(point.longitude) is not a latitude and longitude") }
        try await run(["location", udid, "set", point.simctlText], timeout: 30, udid: udid)
    }

    /// `simctl location <udid> start --speed=<m/s> <waypoints>`: simctl moves the device along the route and then stays
    /// at the last point.
    public func startRoute(_ udid: String, _ route: Route) async throws {
        try route.validate()
        let route = route.downsampled()
        let speed = Coordinate.format(route.speed)
        try await run(
            ["location", udid, "start", "--speed=\(speed)"] + route.waypoints.map(\.simctlText), timeout: 30, udid: udid)
    }

    /// `simctl location <udid> clear`: stops a route and removes the simulated location.
    public func clearLocation(_ udid: String) async throws {
        try await run(["location", udid, "clear"], timeout: 30, udid: udid)
    }

    // MARK: Appearance

    public func setAppearance(_ udid: String, _ appearance: Appearance) async throws {
        try await run(["ui", udid, "appearance", appearance.rawValue], timeout: 30, udid: udid)
    }

    public func setIncreasedContrast(_ udid: String, _ enabled: Bool) async throws {
        try await run(["ui", udid, "increase_contrast", enabled ? "enabled" : "disabled"], timeout: 30, udid: udid)
    }

    // MARK: Status bar

    public func overrideStatusBar(_ udid: String, _ override: StatusBarOverride) async throws {
        try override.validate()
        guard !override.isEmpty else { throw BackendError.failed("status bar: nothing to override") }
        try await run(["status_bar", udid, "override"] + override.arguments, timeout: 30, udid: udid)
    }

    public func clearStatusBar(_ udid: String) async throws {
        try await run(["status_bar", udid, "clear"], timeout: 30, udid: udid)
    }

    // MARK: Apps: installed check, push, privacy, URLs

    /// Fails with a clear message when the app is not installed: `simctl get_app_container` is the one command that
    /// says so reliably (`push` and `privacy` can answer success for an app that is not there).
    public func requireInstalled(_ udid: String, bundleID: String) async throws {
        try BundleIdentifier.validate(bundleID)
        let result = try await run(["get_app_container", udid, bundleID], timeout: 30, udid: udid) { _ in true }
        guard result.exitCode == 0 else {
            let text = (result.err + result.out).lowercased()
            if text.contains("invalid device") { throw BackendError.unknownSimulator(udid) }
            if text.contains("current state") { throw Simctl.error(for: result, command: "get_app_container", udid: udid) }
            throw BackendError.failed("\(bundleID) is not installed on this device")
        }
    }

    /// `simctl push <udid> <bundle> <file>`: the payload goes through a private temporary file, removed at once.
    public func push(_ udid: String, bundleID: String, payload: Data) async throws {
        let json = try PushPayload.validate(payload)
        try await requireInstalled(udid, bundleID: bundleID)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ios-emulator-push-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: file.path, contents: json, attributes: [.posixPermissions: 0o600])
        else { throw BackendError.failed("cannot write a temporary file for the push payload") }
        defer { try? FileManager.default.removeItem(at: file) }
        try await run(["push", udid, bundleID, file.path], timeout: 30, udid: udid)
    }

    /// `simctl privacy <udid> grant|revoke|reset <service> <bundle>`.
    public func setPermission(_ udid: String, bundleID: String, service: PrivacyService, action: PrivacyAction) async throws {
        try await requireInstalled(udid, bundleID: bundleID)
        try await run(["privacy", udid, action.rawValue, service.rawValue, bundleID], timeout: 30, udid: udid)
    }

    public func openURL(_ udid: String, _ url: String) async throws {
        try OpenURL.validate(url)
        try await run(["openurl", udid, url], timeout: 30, udid: udid)
    }

    // MARK: Pasteboard

    /// `simctl pbpaste`: the simulator's pasteboard text, or nil when it holds none.
    public func pasteboardText(_ udid: String) async throws -> String? {
        let result = try await run(["pbpaste", udid], timeout: 30, udid: udid)
        guard !result.stdout.isEmpty else { return nil }
        try Clipboard.checkSize(result.stdout.count)
        guard let text = String(data: result.stdout, encoding: .utf8) else {
            throw BackendError.failed("Clipboard data is not UTF-8 text.")
        }
        return text
    }

    // MARK: Biometrics

    public func biometric(_ udid: String, kind: BiometricKind, action: BiometricAction) async throws {
        for step in BiometricNotifications.steps(kind, action) {
            try await run(["spawn", udid, "notifyutil"] + step, timeout: 30, udid: udid)
        }
    }

    // MARK: Motion

    /// The shake gesture: the Darwin notification Simulator.app posts for Features > Shake Gesture, posted inside the
    /// simulator. Not public API (see `MotionNotifications`).
    public func shake(_ udid: String) async throws {
        try await run(["spawn", udid, "notifyutil", "-p", MotionNotifications.shake], timeout: 30, udid: udid)
    }
}
