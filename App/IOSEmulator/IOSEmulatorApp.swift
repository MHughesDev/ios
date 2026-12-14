import EmulatorCore
import SwiftUI

/// The iOS Emulator app (DeviceLab ADR-0030): a frameless phone you can move around the screen, a side toolbar and
/// an Extended Controls window. Everything it does goes through EmulatorCore, the same core `ios-emulator
/// --headless` uses. IOS-E1 is the skeleton: the windows are placeholders and no simulator boots yet.
@main
struct IOSEmulatorApp: App {
    @StateObject private var model = EmulatorModel()

    var body: some Scene {
        Window("iOS Emulator", id: WindowID.phone) {
            PhoneWindow()
                .environmentObject(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .windowArrangement) {
                OpenExtendedControlsButton()
            }
        }

        Window("Extended Controls", id: WindowID.extendedControls) {
            ExtendedControlsView()
                .environmentObject(model)
        }
        .defaultSize(width: 720, height: 480)
    }
}

enum WindowID {
    static let phone = "phone"
    static let extendedControls = "extended-controls"
}

/// What the windows show. Until IOS-E2 there is no simulator: the phone shows a placeholder spec.
@MainActor
final class EmulatorModel: ObservableObject {
    @Published var spec: DeviceSpec
    @Published var state: DeviceState = .stopped

    init() {
        let catalog = StubSimulatorBackend.defaultCatalog
        spec = DeviceSpec(
            model: catalog.models[0],
            runtime: catalog.runtimes[0],
            display: Display(widthPixels: 1179, heightPixels: 2556, scale: 3)
        )
    }

    /// The toolbar's buttons land here. Nothing is wired to a simulator yet (IOS-E4).
    func perform(_ control: DeviceControl) {
        NSLog("iOS Emulator: %@ is not implemented yet", control.title)
    }
}

private struct OpenExtendedControlsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Extended Controls…") { openWindow(id: WindowID.extendedControls) }
            .keyboardShortcut("e", modifiers: [.command, .shift])
    }
}
