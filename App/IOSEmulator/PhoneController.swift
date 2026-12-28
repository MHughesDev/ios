import AppKit
import CoreSimulatorBridge
import EmulatorCore
import SwiftUI
import UniformTypeIdentifiers

/// What the phone window shows and does. It is a client of `DeviceManager`, the same core headless mode uses: it
/// picks a device (or makes a default one), polls frames for the screen and sends touch, keys and buttons back. The
/// geometry and the input mapping are pure and live in EmulatorCore (`PhoneLayout`, `TouchMapper`, `HIDKeyMap`).
@MainActor
final class PhoneController: ObservableObject {
    @Published private(set) var model: DeviceModel
    /// The name of the device shown; follows a rename from the device manager.
    @Published private(set) var deviceName = ""
    @Published private(set) var display: Display
    @Published var scale: ScaleOption {
        didSet { UserDefaults.standard.set(scale.rawValue, forKey: Self.scaleKey) }
    }
    /// Continuous clockwise degrees, so the skin animates the short way round.
    @Published private(set) var angle: Double = 0
    @Published private(set) var orientation: PhoneOrientation = .portrait
    @Published var alwaysOnTop: Bool {
        didSet { UserDefaults.standard.set(alwaysOnTop, forKey: Self.topKey) }
    }
    @Published private(set) var screenImage: NSImage?
    @Published private(set) var state: DeviceState = .stopped
    /// Shown on the screen while there is no frame: "Starting…", or why there is none.
    @Published private(set) var status = "Starting…"
    /// A short message under the toolbar (a saved screenshot, a control the backend cannot do yet).
    @Published private(set) var notice: String?
    /// The screen of the Mac the window is on: 1, 2 or 3.
    @Published var backingScale: Double = Double(NSScreen.main?.backingScaleFactor ?? 2)
    /// Draw a made-up home screen instead of frames (offscreen screenshots and previews).
    let demo: Bool

    private static let scaleKey = "phone.scale"
    private static let topKey = "phone.alwaysOnTop"

    private var manager: DeviceManager?
    @Published private(set) var deviceID: UUID?
    @Published private(set) var busy = false
    @Published private(set) var isFullScreen = false
    weak var phoneWindow: NSWindow?
    private var fullScreenView: NSView?
    private static let lastDeviceKey = "phone.lastDevice"

    var canInteract: Bool { !busy && (state == .running || state == .quarantined) }
    private var screenID = UUID()
    private var frameTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private let input = AsyncStream<(UUID, InputEvent)>.makeStream()
    private var noticeTask: Task<Void, Never>?
    private var followTask: Task<Void, Never>?

    private enum InputEvent {
        case touch(TouchPhase, Double, Double)
        case key(UInt32, Bool)
        case button(HardwareButton, Bool)
    }

    /// The live window.
    init() {
        let catalog = StubSimulatorBackend.defaultCatalog
        model = catalog.models[0]
        display = DisplayCatalog.display(for: catalog.models[0])
        let saved = UserDefaults.standard.string(forKey: Self.scaleKey).flatMap(ScaleOption.init(rawValue:))
        scale = saved ?? .percent75
        alwaysOnTop = UserDefaults.standard.bool(forKey: Self.topKey)
        demo = false
    }

    /// A window with a made-up screen and no simulator, for offscreen rendering.
    init(preview model: DeviceModel, orientation: PhoneOrientation = .portrait, scale: ScaleOption = .percent75) {
        self.model = model
        display = DisplayCatalog.display(for: model)
        self.scale = scale
        alwaysOnTop = false
        demo = true
        self.orientation = orientation
        angle = orientation.degrees
        state = .running
    }

    var skin: Skin { SkinCatalog.skin(for: model) }

    /// The layout as the user sees it, in the current orientation.
    var layout: PhoneLayout {
        PhoneLayout(skin: skin, display: display, orientation: orientation, scale: scale, backingScale: backingScale)
    }

    /// The skin drawn upright; the view turns it, so the rotation can animate.
    var portraitLayout: PhoneLayout {
        PhoneLayout(skin: skin, display: display, orientation: .portrait, scale: scale, backingScale: backingScale)
    }

    // MARK: Device

    func boot() async {
        guard manager == nil, !demo else { return }
        manager = SharedDevices.manager
        follow()
        let events = input.stream
        inputTask = Task { [weak self] in
            for await (id, event) in events {
                guard let self else { return }
                await self.deliver(event, to: id)
            }
        }
        await open()
    }

    /// Switching only changes the displayed device. Stop is a separate, explicit action.
    func open(_ id: UUID? = nil) async {
        guard let manager, !busy else { return }
        busy = true
        defer { busy = false }
        clearFrame()
        do {
            let record: DeviceRecord
            if let id {
                record = try await manager.device(id)
            } else {
                let lastID = UserDefaults.standard.string(forKey: Self.lastDeviceKey).flatMap { UUID(uuidString: $0) }
                if let saved = PhoneFollow.preferred(in: try await manager.devices(), lastID: lastID) {
                    record = saved
                } else {
                    let options = try await manager.newDeviceOptions()
                    guard let runtime = options.defaultRuntime else {
                        throw BackendError.unavailable("No iOS runtime installed. \(RuntimeHelp.summary)")
                    }
                    guard let model = options.defaultModel else {
                        throw BackendError.unavailable("No simulator models available. Check Xcode settings.")
                    }
                    status = "Creating \(model.name)…"
                    record = try await manager.create(model: model, runtime: runtime, name: nil)
                }
            }
            adopt(record)
            status = "Opening \(record.name)…"
            state = .starting
            let opened = try await manager.openInWindow(record.id)
            displayRecord(opened)
            if opened.state == .running || opened.state == .quarantined {
                UserDefaults.standard.set(opened.id.uuidString, forKey: Self.lastDeviceKey)
            }
        } catch {
            status = "\(error)\nOpen Devices to check the runtime or select another device."
            state = .error
        }
    }

    func stop(_ id: UUID) async {
        guard let manager, !busy else { return }
        busy = true
        defer { busy = false }
        if deviceID == id {
            clearFrame()
            state = .stopping
            status = "Stopping \(deviceName)…"
        }
        do {
            let record = try await manager.stopInWindow(id)
            if deviceID == id { displayRecord(record) }
            else if let error = record.lastError { show(error) }
        } catch {
            if deviceID == id {
                state = .error
                status = String(describing: error)
            } else { show(String(describing: error)) }
        }
    }

    private func clearFrame() {
        screenID = UUID()
        frameTask?.cancel()
        frameTask = nil
        screenImage = nil
    }

    private func displayRecord(_ record: DeviceRecord) {
        clearFrame()
        adopt(record)
        status = record.lastError ?? "\(record.name) is \(record.state.rawValue)."
        switch record.state {
        case .running, .quarantined:
            if record.state == .quarantined { show("Automation unavailable. Retry in Devices.") }
            else { status = "Connecting to \(record.name)…" }
            startFrames()
        case .stopped:
            status = "\(record.name) is stopped. Press Start or choose another device."
        default: break
        }
    }

    /// Follows the device manager through the one shared store observer: a rename shows, and a delete of the device
    /// shown moves the window to another device, or says there is none.
    private func follow() {
        followTask = Task { [weak self] in
            for await changes in await SharedDevices.observer.changes() {
                guard let self else { return }
                await self.apply(changes)
            }
        }
    }

    private func apply(_ changes: [DeviceChange]) async {
        guard let manager else { return }
        guard let remaining = try? await manager.devices(), !busy else { return }
        switch PhoneFollow.react(to: changes, following: deviceID, remaining: remaining) {
        case .nothing: break
        case .rename(let name): deviceName = name
        case .switchTo(let record):
            displayRecord(record)
        case .noDevice:
            clearFrame()
            deviceID = nil
            screenImage = nil
            deviceName = ""
            state = .stopped
            status = "The device was deleted. Make one in Devices."
        }
    }

    private func adopt(_ record: DeviceRecord) {
        if deviceID != record.id {
            orientation = .portrait
            angle = 0
        }
        deviceID = record.id
        deviceName = record.name
        model = record.spec.model
        display = record.spec.display
        state = record.state
    }

    // MARK: Frames

    private func startFrames() {
        frameTask?.cancel()
        frameTask = Task { [weak self] in
            var pacer = FramePacer()
            while !Task.isCancelled {
                guard let self else { return }
                let started = Date()
                let ok = await self.pollFrame()
                let pause = pacer.delay(lastDuration: Date().timeIntervalSince(started), succeeded: ok)
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
        }
    }

    private func pollFrame() async -> Bool {
        guard let manager, let deviceID else { return false }
        let layout = self.layout
        let request = FrameRequest(
            format: scale == .pixelAccurate ? .png : .jpeg, quality: 0.8, maxWidth: isFullScreen ? 0 : layout.frameMaxWidth)
        do {
            let frame = try await manager.frame(deviceID, request: request)
            guard !Task.isCancelled, self.deviceID == deviceID else { return false }
            guard let image = NSImage(data: frame.data) else {
                throw BackendError.failed("Cannot decode the simulator screen.")
            }
            screenImage = image
            if frame.width != display.widthPixels || frame.height != display.heightPixels, frame.width > 0 {
                // The first frame is the truth; the DL-15 size was only a guess.
                display = Display(widthPixels: frame.width, heightPixels: frame.height, scale: display.scale)
            }
            return true
        } catch {
            guard !Task.isCancelled, self.deviceID == deviceID else { return false }
            screenImage = nil
            status = "\(error)\nRetry from Devices."
            return false
        }
    }

    // MARK: Input

    func touch(_ phase: TouchPhase, at point: PhonePoint, drawn: PhoneSize) {
        let f = TouchMapper.fractions(point: point, drawn: drawn, orientation: orientation)
        enqueue(.touch(phase, f.x, f.y))
    }

    func key(usage: UInt32, down: Bool) { enqueue(.key(usage, down)) }

    // An input queued for a previous device must never land on the new screen.
    private func enqueue(_ event: InputEvent) {
        guard let deviceID, canInteract else { return }
        input.continuation.yield((deviceID, event))
    }

    private func deliver(_ event: InputEvent, to deviceID: UUID) async {
        guard let manager else { return }
        do {
            switch event {
            case .touch(let phase, let x, let y): try await manager.touch(deviceID, phase: phase, x: x, y: y)
            case .key(let usage, let down): try await manager.key(deviceID, usage: usage, down: down)
            case .button(let button, let down): try await manager.button(deviceID, button, down: down)
            }
        } catch {
            show(String(describing: error))
        }
    }

    // MARK: Full screen

    /// Present only the screen on the phone's current monitor. The original window
    /// keeps its position, zoom and pin state while both views share one frame stream.
    func toggleFullScreen() {
        if let view = fullScreenView {
            if view.isInFullScreenMode { view.exitFullScreenMode(options: nil) }
            noticeTask?.cancel()
            notice = nil
            fullScreenView = nil
            isFullScreen = false
            phoneWindow?.makeKeyAndOrderFront(nil)
            return
        }
        guard let screen = phoneWindow?.screen ?? NSScreen.main else { return }
        let view = NSHostingView(rootView: FullScreenPhone(controller: self))
        view.frame = NSRect(origin: .zero, size: screen.frame.size)
        let options: NSApplication.PresentationOptions = [.autoHideMenuBar, .autoHideDock]
        guard view.enterFullScreenMode(screen, withOptions: [
            .fullScreenModeAllScreens: false,
            .fullScreenModeApplicationPresentationOptions: options.rawValue,
        ]) else { return show("Could not enter full screen.") }
        fullScreenView = view
        isFullScreen = true
        view.window?.makeKeyAndOrderFront(nil)
        show("Press Esc to exit full screen")
    }

    // MARK: Toolbar

    func perform(_ control: DeviceControl) {
        switch ControlAction.action(for: control) {
        case .press(let button):
            guard let deviceID, canInteract else { return }
            input.continuation.yield((deviceID, .button(button, true)))
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000)
                self?.input.continuation.yield((deviceID, .button(button, false)))
            }
        case .rotate(let clockwise): rotate(clockwise: clockwise)
        case .screenshot: saveScreenshot()
        case .shake:
            guard let manager, let deviceID else { return show("No device is running yet.") }
            Task { [weak self] in
                do { try await manager.shake(deviceID) } catch { self?.show(String(describing: error)) }
            }
        case .unsupported(let why): show(why)
        }
    }

    /// Turns the skin and the picture, and asks the simulator to turn too. Where the bridge cannot (no orientation call
    /// on this Xcode: `DeviceGaps.orientation`) the simulator stays portrait and the window says so.
    func rotate(clockwise: Bool) {
        withAnimation(.easeInOut(duration: 0.4)) {
            angle += clockwise ? 90 : -90
            orientation = clockwise ? orientation.rotatedClockwise : orientation.rotatedCounterClockwise
        }
        guard let manager, let deviceID else { return }
        let turned = orientation
        Task { [weak self] in
            do { try await manager.setOrientation(deviceID, turned) } catch { self?.show(String(describing: error)) }
        }
    }

    func setScale(_ option: ScaleOption) {
        withAnimation(.easeInOut(duration: 0.2)) { scale = option }
    }

    func installAndLaunch() async {
        guard let manager, let id = deviceID, !busy, state == .running else { return }
        if isFullScreen { toggleFullScreen() }
        let name = deviceName
        let picker = NSOpenPanel()
        picker.title = "Install and Launch App"
        picker.message = "Choose a trusted iOS Simulator build for \(name). It will replace any installed copy with the same bundle identifier."
        picker.prompt = "Install and Launch"
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.treatsFilePackagesAsDirectories = false
        guard picker.runModal() == .OK, let app = picker.url else { return }
        guard id == deviceID, !busy, state == .running else {
            return show("The selected device changed. Choose an app again.")
        }
        busy = true
        defer { busy = false }
        show("Installing \(app.lastPathComponent)…")
        do {
            let identifier = try await manager.installAndLaunchInWindow(app, on: id)
            show("Launched \(identifier) on \(name)")
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not run \(app.lastPathComponent) on \(name)"
            alert.informativeText = String(describing: error)
            alert.runModal()
        }
    }

    private var screenshotTarget: PhoneScreenshotTarget? {
        guard canInteract, let deviceID else { return nil }
        return PhoneScreenshotTarget(deviceID: deviceID, screenID: screenID)
    }

    /// Bind the request before scheduling the task, while the original screen is still selected.
    private func saveScreenshot() {
        guard let manager, let target = screenshotTarget else { return show("No device is ready for a screenshot.") }
        Task {
            do {
                let url = try await target.save(
                    current: { self.screenshotTarget },
                    capture: { id in
                        let frame = try await manager.frame(id, request: FrameRequest(format: .png, maxWidth: 0))
                        return frame.data
                    },
                    destination: {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.png]
                        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                        panel.nameFieldStringValue = "iOS Screenshot \(stamp).png"
                        return panel.runModal() == .OK ? panel.url : nil
                    })
                if let url, target.isCurrent(screenshotTarget) { show("Saved \(url.lastPathComponent)") }
            } catch {
                if target.isCurrent(screenshotTarget) { show(String(describing: error)) }
            }
        }
    }

    func show(_ message: String) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { self?.notice = nil }
        }
    }
}
