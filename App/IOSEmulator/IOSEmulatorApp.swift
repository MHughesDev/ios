import EmulatorCore
import SwiftUI

/// The iOS Emulator app (DeviceLab ADR-0030): a frameless phone you can move around the screen, a side toolbar and
/// an Extended Controls window. Everything it does goes through EmulatorCore, the same core `ios-emulator
/// --headless` uses. `--render-screenshots <dir>` draws the window offscreen to PNGs and exits (CI uses it).
@main
struct IOSEmulatorApp: App {
    @StateObject private var controller = PhoneController()

    init() {
        if let directory = ScreenshotRun.directory(arguments: CommandLine.arguments) {
            MainActor.assumeIsolated { ScreenshotRun.runAndExit(into: directory) }
        }
    }

    var body: some Scene {
        Window("iOS Emulator", id: WindowID.phone) {
            PhoneWindow()
                .environmentObject(controller)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Install and Launch App…") { Task { await controller.installAndLaunch() } }
                    .disabled(controller.busy || controller.state != .running)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { UpdateNotice.run() }
            }
            CommandGroup(after: .windowArrangement) {
                OpenExtendedControlsButton()
                OpenDevicesButton()
            }
            CommandMenu("Device") {
                Button(controller.isFullScreen ? "Exit Full Screen" : "Enter Full Screen") {
                    controller.toggleFullScreen()
                }
                .keyboardShortcut("f", modifiers: [.command, .control])
                Divider()
                Button("Rotate Left") { controller.rotate(clockwise: false) }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Rotate Right") { controller.rotate(clockwise: true) }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Home") { controller.perform(.home) }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Lock") { controller.perform(.lock) }
                    .keyboardShortcut("l", modifiers: .command)
                Button("Screenshot…") { controller.perform(.screenshot) }
                    .keyboardShortcut("s", modifiers: .command)
                Divider()
                Toggle("Always on Top", isOn: $controller.alwaysOnTop)
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Picker("Scale", selection: Binding(get: { controller.scale }, set: { controller.setScale($0) })) {
                    ForEach(ScaleOption.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
        }

        Window("Extended Controls", id: WindowID.extendedControls) {
            ExtendedControlsView().environmentObject(controller)
        }
        .defaultSize(width: 720, height: 480)

        Window("Devices", id: DeviceManagerWindow.id) {
            DeviceManagerView().environmentObject(controller)
        }
        .defaultSize(width: 620, height: 420)
    }
}

enum WindowID {
    static let phone = "phone"
    static let extendedControls = "extended-controls"
}

private struct OpenExtendedControlsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Extended Controls…") { openWindow(id: WindowID.extendedControls) }
            .keyboardShortcut("e", modifiers: [.command, .shift])
    }
}
