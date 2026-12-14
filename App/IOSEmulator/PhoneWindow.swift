import AppKit
import EmulatorCore
import SwiftUI

/// The phone window: the device skin and, beside it, the floating side toolbar, on a transparent, frameless window
/// that is dragged by its background (the bezel).
struct PhoneWindow: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            PhoneSkin()
            SideToolbar()
        }
        .padding(20)
        .background(FramelessWindow())
    }
}

/// A placeholder device skin: a rounded bezel, the screen and a Dynamic Island. Per-model skins are IOS-E4.
struct PhoneSkin: View {
    @EnvironmentObject private var model: EmulatorModel

    /// The window shows the screen at this fraction of its size in points.
    private let zoom = 0.75
    private let bezel = 14.0

    var body: some View {
        let width = model.spec.display.widthPoints * zoom
        let height = model.spec.display.heightPoints * zoom
        ZStack {
            RoundedRectangle(cornerRadius: 58 * zoom + bezel, style: .continuous)
                .fill(Color.black)
                .frame(width: width + bezel * 2, height: height + bezel * 2)
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
            RoundedRectangle(cornerRadius: 58 * zoom, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                .frame(width: width, height: height)
                .overlay(screenPlaceholder)
            Capsule()
                .fill(Color.black)
                .frame(width: 126 * zoom, height: 37 * zoom)
                .offset(y: -height / 2 + 11 * zoom + 18 * zoom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(model.spec.model.name) screen")
    }

    private var screenPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "iphone")
                .font(.system(size: 34, weight: .light))
            Text(model.spec.model.name)
                .font(.headline)
            Text("\(model.spec.runtime.displayName) · \(model.state.rawValue)")
                .font(.subheadline)
            Text("No simulator yet")
                .font(.caption)
                .padding(.top, 4)
        }
        .foregroundStyle(.white.opacity(0.75))
    }
}

/// The floating side toolbar, like the Android Emulator's: window buttons, the hardware controls and the way into
/// Extended Controls. The hardware buttons do nothing yet (IOS-E4).
struct SideToolbar: View {
    @EnvironmentObject private var model: EmulatorModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 4) {
            ToolbarButton(title: "Close", symbol: "xmark") { NSApp.terminate(nil) }
            ToolbarButton(title: "Minimize", symbol: "minus") { NSApp.keyWindow?.miniaturize(nil) }
            Divider().frame(width: 24).padding(.vertical, 4)
            ForEach(DeviceControl.allCases, id: \.self) { control in
                ToolbarButton(title: control.title, symbol: control.symbol) { model.perform(control) }
            }
            Divider().frame(width: 24).padding(.vertical, 4)
            ToolbarButton(title: "Extended Controls", symbol: "ellipsis") {
                openWindow(id: WindowID.extendedControls)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }
}

private struct ToolbarButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Makes the hosting NSWindow frameless: no title bar or traffic lights, a clear background so only the phone and
/// the toolbar show, and dragging anywhere on the background moves the window.
struct FramelessWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowConfiguringView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class WindowConfiguringView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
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
        }
    }
}
