import AppKit
import EmulatorCore
import SwiftUI
import UniformTypeIdentifiers

/// What the Extended Controls window knows and does. Every control goes through `DeviceManager`, the same core
/// `ios-emulator --headless` serves `devicelab-emu/1` from; this type only picks the device, runs one control at a time
/// and reports the result. It reads the same device records as the phone window (they are on disk), so the controls
/// act on whichever device is running there.
@MainActor
final class ExtendedControlsModel: ObservableObject {
    struct Target: Identifiable, Equatable {
        let id: UUID
        let name: String
        let model: String
        let biometric: BiometricKind
    }

    typealias Report = ExtendedControlSession.Report

    @Published private(set) var targets: [Target] = []
    @Published private(set) var session = ExtendedControlSession()

    var selected: UUID? {
        get { session.deviceID }
        set { session.select(newValue) }
    }

    var result: Report? {
        get { session.report }
        set { session.report = newValue }
    }

    var busy: Bool { session.pending != nil }

    /// An old text editor may finish editing while SwiftUI replaces it.
    var clipboardField: Binding<String> {
        let editor = session.editorID
        return Binding(
            get: { self.session.editorID == editor ? self.session.clipboardText : "" },
            set: { self.session.editClipboard($0, from: editor) })
    }

    /// A route's waypoints as loaded from a GPX file.
    @Published private(set) var loadedRoute: [Coordinate] = []
    @Published private(set) var loadedRouteName: String?

    let manager: DeviceManager
    private var refreshTask: Task<Void, Never>?

    init(manager: DeviceManager? = nil) {
        if let manager {
            self.manager = manager
        } else {
            self.manager = SharedDevices.manager
        }
    }

    var target: Target? { targets.first { $0.id == selected } }

    /// Polls the device records, so a device started in the phone window shows up.
    func startWatching() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stopWatching() {
        refreshTask?.cancel()
        refreshTask = nil
        targets = []
        session = ExtendedControlSession()
    }

    func refresh() async {
        let records = ((try? await manager.devices()) ?? []).filter { $0.control == nil && $0.state == .running }
        guard !Task.isCancelled else { return }
        targets = records.map {
            Target(
                id: $0.id, name: $0.name, model: $0.spec.model.name,
                biometric: BiometricKind.forModel($0.spec.model.identifier))
        }
        if let selected, !targets.contains(where: { $0.id == selected }) { self.selected = nil }
        if selected == nil, let first = targets.first { selected = first.id }
    }

    private func perform(_ what: String, _ work: @escaping (DeviceManager, UUID) async throws -> String) {
        run(what) { manager, id in
            let message = try await work(manager, id)
            return (message, nil)
        }
    }

    /// A command already sent stays on its original device. Only the current
    /// selection may update the clipboard, result or progress indicator.
    private func run(
        _ what: String, _ work: @escaping (DeviceManager, UUID) async throws -> (message: String, clipboard: String?)
    ) {
        guard selected != nil else {
            result = Report(message: "Start a device first.", isError: true)
            return
        }
        guard let request = session.begin() else { return }
        Task {
            guard request == session.pending else { return }
            do {
                let update = try await work(manager, request.deviceID)
                session.finish(request, report: Report(message: update.message, isError: false), clipboard: update.clipboard)
            } catch {
                session.finish(request, report: Report(message: "\(what) failed: \(error)", isError: true))
            }
        }
    }

    // MARK: Controls

    func setLocation(latitude: String, longitude: String) {
        guard let lat = Double(latitude.trimmingCharacters(in: .whitespaces)),
            let lon = Double(longitude.trimmingCharacters(in: .whitespaces)),
            Coordinate(latitude: lat, longitude: lon).isValid
        else {
            result = Report(message: "Latitude is -90 to 90 and longitude is -180 to 180.", isError: true)
            return
        }
        perform("Set location") { manager, id in
            try await manager.setLocation(id, Coordinate(latitude: lat, longitude: lon))
            return "Location set to \(Coordinate(latitude: lat, longitude: lon).simctlText)."
        }
    }

    func clearLocation() {
        perform("Clear location") { manager, id in
            try await manager.clearLocation(id)
            return "Simulated location removed."
        }
    }

    func playRoute(speed: Double) {
        let points = loadedRoute
        perform("Play route") { manager, id in
            try await manager.playRoute(id, Route(waypoints: points, speed: speed))
            return "Playing \(points.count) waypoints at \(Coordinate.format(speed)) m/s."
        }
    }

    /// Reads a GPX file into the route.
    func loadRoute(from url: URL) {
        do {
            let points = try RouteFile.parseGPX(Data(contentsOf: url))
            guard points.count >= 2 else { throw BackendError.failed("the file has \(points.count) point; a route needs two") }
            loadedRoute = points
            loadedRouteName = url.lastPathComponent
            result = Report(message: "Loaded \(points.count) waypoints from \(url.lastPathComponent).", isError: false)
        } catch {
            result = Report(message: "Cannot load the route: \(error)", isError: true)
        }
    }

    func chooseRouteFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "gpx") ?? .xml]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a GPX file (track, route or waypoints)."
        if panel.runModal() == .OK, let url = panel.url { loadRoute(from: url) }
    }

    func setAppearance(_ appearance: Appearance) {
        perform("Appearance") { manager, id in
            try await manager.setAppearance(id, appearance)
            return "Appearance is \(appearance.rawValue)."
        }
    }

    func setIncreasedContrast(_ enabled: Bool) {
        perform("Increased contrast") { manager, id in
            try await manager.setIncreasedContrast(id, enabled)
            return "Increased contrast \(enabled ? "on" : "off")."
        }
    }

    func setBattery(level: Int, state: BatteryState) {
        perform("Battery") { manager, id in
            try await manager.setBattery(id, level: level, state: state)
            return "Status bar shows \(level)% \(state.rawValue)."
        }
    }

    func overrideStatusBar(_ override: StatusBarOverride) {
        guard !override.isEmpty else {
            result = Report(message: "Turn on at least one field to override.", isError: true)
            return
        }
        perform("Status bar") { manager, id in
            try await manager.overrideStatusBar(id, override)
            return "Status bar overridden."
        }
    }

    func clearStatusBar() {
        perform("Clear status bar") { manager, id in
            try await manager.clearStatusBar(id)
            return "Status bar back to the real one."
        }
    }

    func push(bundleID: String, payload: String) {
        perform("Push") { manager, id in
            try await manager.pushNotification(id, bundleID: bundleID, payload: Data(payload.utf8))
            return "Push delivered to \(bundleID)."
        }
    }

    func setPermission(bundleID: String, service: PrivacyService, action: PrivacyAction) {
        perform("Permission") { manager, id in
            try await manager.setPermission(id, bundleID: bundleID, service: service, action: action)
            return "\(service.title): \(action.rawValue) for \(bundleID)."
        }
    }

    func biometric(_ action: BiometricAction) {
        let name = target?.biometric.title ?? "Biometrics"
        perform(name) { manager, id in
            try await manager.biometric(id, action)
            switch action {
            case .enroll: return "Enrolled."
            case .unenroll: return "Unenrolled."
            case .match: return "Sent a matching \(name)."
            case .nonmatch: return "Sent a \(name) that does not match."
            }
        }
    }

    func openURL(_ url: String) {
        perform("Open URL") { manager, id in
            try await manager.openURL(id, url.trimmingCharacters(in: .whitespacesAndNewlines))
            return "Opened the URL."
        }
    }

    func readClipboard() {
        run("Read clipboard") { manager, id in
            let text = try await manager.pasteboardText(id)
            let message = text.map { "Read \($0.count) characters." } ?? "The simulator's clipboard holds no text."
            return (message, text ?? "")
        }
    }

    func writeClipboard(_ text: String) {
        perform("Write clipboard") { manager, id in
            guard text.utf8.count <= Clipboard.maxBytes else { throw BackendError.failed("the text is over 1 MiB") }
            try await manager.pasteboard(id, text: text)
            return "The simulator's clipboard now holds \(text.count) characters."
        }
    }

    /// The Mac's clipboard text, to send to the simulator.
    var macClipboard: String? { NSPasteboard.general.string(forType: .string) }

    func copyToMac(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        result = Report(message: "Copied to the Mac's clipboard.", isError: false)
    }
}
