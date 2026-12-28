import AppKit
import EmulatorCore
import SwiftUI

/// The phone window: the device skin with the live screen and, beside it, the floating side toolbar, on a
/// transparent, frameless window that is dragged by its background (the bezel).
struct PhoneWindow: View {
    @EnvironmentObject private var controller: PhoneController

    var body: some View {
        PhoneContent(controller: controller, interactive: true)
            .background(FramelessWindow(controller: controller))
            .task { await controller.boot() }
    }
}

/// The phone and its toolbar. `interactive: false` leaves out the views that wrap AppKit (input, window setup) so
/// `ImageRenderer` can draw it offscreen for the CI screenshots.
struct PhoneContent: View {
    @ObservedObject var controller: PhoneController
    let interactive: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            PhoneStage(controller: controller, interactive: interactive)
            SideToolbar(controller: controller, interactive: interactive)
        }
        .padding(.trailing, PhoneLayout.shadowMargin)
        .overlay(alignment: .bottom) {
            if let notice = controller.notice {
                Text(notice)
                    .font(.caption)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.8), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.notice)
    }
}

/// The skin turned to the current orientation, with the input layer over the screen.
struct PhoneStage: View {
    @ObservedObject var controller: PhoneController
    let interactive: Bool

    var body: some View {
        let layout = controller.layout
        let upright = controller.portraitLayout
        ZStack(alignment: .topLeading) {
            PhoneSkinView(layout: upright, fill: fill)
                .frame(width: upright.bodySize.width, height: upright.bodySize.height)
                .rotationEffect(.degrees(controller.angle))
                .frame(width: layout.bodySize.width, height: layout.bodySize.height)
            if interactive {
                ScreenInput(controller: controller)
                    .id(controller.deviceID)
                    .frame(width: layout.screenSize.width, height: layout.screenSize.height)
                    .offset(x: layout.screenOrigin.x, y: layout.screenOrigin.y)
            }
        }
        .frame(width: layout.bodySize.width, height: layout.bodySize.height)
        .padding(PhoneLayout.shadowMargin)
        .accessibilityLabel("\(controller.deviceName.isEmpty ? controller.model.name : controller.deviceName) screen")
    }

    private var fill: ScreenFill {
        if controller.demo { return .demo(name: controller.model.name) }
        if let image = controller.screenImage { return .frame(image) }
        return .status(controller.status)
    }
}

/// Fullscreen uses the native screen aspect ratio, independent of the phone's
/// windowed zoom. The input view covers only the rendered pixels, never the bars.
struct FullScreenPhone: View {
    @ObservedObject var controller: PhoneController
    /// An offscreen test frame goes through the same rendering path as a simulator frame.
    var previewFrame: NSImage? = nil

    var body: some View {
        GeometryReader { proxy in
            let viewport = PhoneSize(width: proxy.size.width, height: proxy.size.height)
            let fitted = controller.layout.fullScreenSize(in: viewport)
            let landscape = controller.orientation.isLandscape
            ZStack {
                Color.black
                ZStack {
                    if let image = controller.screenImage ?? previewFrame {
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: landscape ? fitted.height : fitted.width,
                                   height: landscape ? fitted.width : fitted.height)
                            .rotationEffect(.degrees(controller.angle))
                    } else {
                        Text(controller.status)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding()
                    }
                }
                .frame(width: fitted.width, height: fitted.height)
                .overlay {
                    if !controller.demo {
                        ScreenInput(controller: controller)
                            .id(controller.deviceID)
                            .frame(width: fitted.width, height: fitted.height)
                    }
                }
            }
            .frame(width: viewport.width, height: viewport.height)
            .overlay(alignment: .bottom) {
                if let notice = controller.notice {
                    Text(notice).padding(10)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.8), in: Capsule())
                        .padding(.bottom, 24)
                        .allowsHitTesting(false)
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onExitCommand { if controller.isFullScreen { controller.toggleFullScreen() } }
    }
}

/// The floating side toolbar, like the Android Emulator's: window buttons, always on top, scale, the hardware
/// controls and the way into Extended Controls.
struct SideToolbar: View {
    @ObservedObject var controller: PhoneController
    let interactive: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 4) {
            toolbarButton(title: "Close", symbol: "xmark") { NSApp.terminate(nil) }
            toolbarButton(title: "Minimize", symbol: "minus") { NSApp.keyWindow?.miniaturize(nil) }
            toolbarButton(
                title: controller.alwaysOnTop ? "Always on top: on" : "Always on top: off",
                symbol: controller.alwaysOnTop ? "pin.fill" : "pin"
            ) { controller.alwaysOnTop.toggle() }
            Group {
                toolbarButton(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right") {
                    controller.toggleFullScreen()
                }
                toolbarButton(title: "Devices", symbol: "iphone.and.ipad") {
                    if interactive { openWindow(id: DeviceManagerWindow.id) }
                }
                if controller.canInteract {
                    toolbarButton(title: "Stop", symbol: "stop.fill") {
                        if let id = controller.deviceID { Task { await controller.stop(id) } }
                    }
                } else {
                    let retry = controller.state == .error
                    toolbarButton(title: retry ? "Retry" : "Start", symbol: retry ? "arrow.clockwise" : "play.fill") {
                        Task { await controller.open(controller.deviceID) }
                    }
                    .disabled(controller.busy)
                }
            }
            if interactive {
                Menu {
                    ForEach(ScaleOption.allCases, id: \.self) { option in
                        Button {
                            controller.setScale(option)
                        } label: {
                            if controller.scale == option { Label(option.rawValue, systemImage: "checkmark") } else { Text(option.rawValue) }
                        }
                    }
                } label: {
                    icon("magnifyingglass")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Scale: \(controller.scale.rawValue)")
                .accessibilityLabel("Scale")
            } else {
                icon("magnifyingglass")
            }
            Divider().frame(width: 24).padding(.vertical, 4)
            ForEach(DeviceControl.allCases, id: \.self) { control in
                toolbarButton(title: control.title, symbol: control.symbol) { controller.perform(control) }
            }
            Divider().frame(width: 24).padding(.vertical, 4)
            toolbarButton(title: "Extended Controls", symbol: "ellipsis") {
                if interactive { openWindow(id: WindowID.extendedControls) }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.92), in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }

    // ImageRenderer cannot draw native AppKit controls. Use the very same SF Symbol
    // labels and hit-area dimensions in the offscreen capture, without the wrappers.
    @ViewBuilder
    private func toolbarButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        if interactive {
            Button(action: action) { icon(symbol) }
                .buttonStyle(.borderless)
                .help(title)
                .accessibilityLabel(title)
        } else {
            icon(symbol)
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
    }
}

/// Makes the hosting NSWindow frameless: no title bar or traffic lights, a clear background so only the phone and
/// the toolbar show, and dragging anywhere on the background moves the window. It also applies "always on top" and
/// reports the display's backing scale (for pixel-accurate).
struct FramelessWindow: NSViewRepresentable {
    let controller: PhoneController

    func makeNSView(context: Context) -> WindowConfiguringView {
        let view = WindowConfiguringView()
        view.controller = controller
        return view
    }

    func updateNSView(_ view: WindowConfiguringView, context: Context) {
        view.window?.level = controller.alwaysOnTop ? .floating : .normal
    }

    final class WindowConfiguringView: NSView {
        weak var controller: PhoneController?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            controller?.phoneWindow = window
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = true
            }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false  // the skin and the toolbar draw their own
            window.isMovableByWindowBackground = true
            window.level = (controller?.alwaysOnTop ?? false) ? .floating : .normal
            controller?.backingScale = Double(window.backingScaleFactor)
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                guard let window else { return }
                MainActor.assumeIsolated { self?.controller?.backingScale = Double(window.backingScaleFactor) }
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }
}
