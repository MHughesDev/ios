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
    private var deviceID: UUID?
    private var frameTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private let input = AsyncStream<InputEvent>.makeStream()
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

    /// Picks the first device (a running one first) or creates a default iPhone, starts it and begins polling frames.
    func boot() async {
        guard manager == nil, !demo else { return }
        let manager = SharedDevices.manager
        self.manager = manager
        follow()
        let events = input.stream
        inputTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                await self.deliver(event)
            }
        }
        do {
            var record: DeviceRecord
            let existing = try await manager.devices()
            if let first = existing.first(where: { $0.state == .running }) ?? existing.first {
                record = first
            } else {
                let catalog = try await manager.catalog()
                guard let runtime = catalog.runtimes.first else {
                    throw BackendError.unavailable("no iOS runtime is installed (Xcode > Settings > Components)")
                }
                guard
                    let chosen = catalog.models.first(where: { $0.name == "iPhone 16" })
                        ?? catalog.models.first(where: { $0.family == .phone })
                else { throw BackendError.unavailable("this Xcode has no iPhone device type") }
                status = "Creating \(chosen.name)…"
                record = try await manager.create(
                    name: chosen.name,
                    spec: DeviceSpec(model: chosen, runtime: runtime, display: DisplayCatalog.display(for: chosen)))
            }
            adopt(record)
            if record.state != .running {
                status = "Starting \(record.name)…"
                record = try await manager.start(record.id)
                adopt(record)
            }
            startFrames()
        } catch {
            status = String(describing: error)
            state = .error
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
        let remaining = (try? await manager.devices()) ?? []
        switch PhoneFollow.react(to: changes, following: deviceID, remaining: remaining) {
        case .nothing: break
        case .rename(let name): deviceName = name
        case .switchTo(let record):
            frameTask?.cancel()
            screenImage = nil
            adopt(record)
            if record.state == .running {
                startFrames()
            } else {
                status = "\(record.name) is \(record.state.rawValue)."
            }
        case .noDevice:
            frameTask?.cancel()
            frameTask = nil
            deviceID = nil
            screenImage = nil
            deviceName = ""
            state = .stopped
            status = "The device was deleted. Make one in Devices."
        }
    }

    private func adopt(_ record: DeviceRecord) {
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
            format: scale == .pixelAccurate ? .png : .jpeg, quality: 0.8, maxWidth: layout.frameMaxWidth)
        do {
            let frame = try await manager.frame(deviceID, request: request)
            guard let image = NSImage(data: frame.data) else { return false }
            screenImage = image
            if frame.width != display.widthPixels || frame.height != display.heightPixels, frame.width > 0 {
                // The first frame is the truth; the DL-15 size was only a guess.
                display = Display(widthPixels: frame.width, heightPixels: frame.height, scale: display.scale)
            }
            if state != .running { state = .running }
            return true
        } catch {
            status = String(describing: error)
            return false
        }
    }

    // MARK: Input

    func touch(_ phase: TouchPhase, at point: PhonePoint, drawn: PhoneSize) {
        let f = TouchMapper.fractions(point: point, drawn: drawn, orientation: orientation)
        input.continuation.yield(.touch(phase, f.x, f.y))
    }

    func key(usage: UInt32, down: Bool) { input.continuation.yield(.key(usage, down)) }

    private func deliver(_ event: InputEvent) async {
        guard let manager, let deviceID else { return }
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

    // MARK: Toolbar

    func perform(_ control: DeviceControl) {
        switch ControlAction.action(for: control) {
        case .press(let button):
            input.continuation.yield(.button(button, true))
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000)
                self?.input.continuation.yield(.button(button, false))
            }
        case .rotate(let clockwise): rotate(clockwise: clockwise)
        case .screenshot: Task { await saveScreenshot() }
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

    /// Saves the screen at its full size as a PNG.
    func saveScreenshot() async {
        guard let manager, let deviceID else { return show("No device is running yet.") }
        do {
            let frame = try await manager.frame(deviceID, request: FrameRequest(format: .png, maxWidth: 0))
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            panel.nameFieldStringValue = "iOS Screenshot \(stamp).png"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try frame.data.write(to: url)
            show("Saved \(url.lastPathComponent)")
        } catch {
            show(String(describing: error))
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
