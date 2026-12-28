import EmulatorCore
import SwiftUI

/// The Extended Controls window, like the Android Emulator's: a list of controls on the left, the selected control's
/// panel on the right, the device it acts on and the last result below. Every control calls `DeviceManager` (through
/// `ExtendedControlsModel`) and is also served by `devicelab-emu/1`, except those the README lists as window-only.
struct ExtendedControlsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case location = "Location"
        case network = "Network conditions"
        case appearance = "Appearance"
        case statusBar = "Battery and status bar"
        case push = "Push notifications"
        case privacy = "Privacy permissions"
        case biometrics = "Biometrics"
        case clipboard = "Clipboard"
        case openURL = "Open URL"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .location: return "location"
            case .network: return "antenna.radiowaves.left.and.right"
            case .appearance: return "circle.lefthalf.filled"
            case .statusBar: return "battery.75percent"
            case .push: return "bell.badge"
            case .privacy: return "hand.raised"
            case .biometrics: return "faceid"
            case .clipboard: return "doc.on.clipboard"
            case .openURL: return "link"
            }
        }
    }

    @EnvironmentObject private var phone: PhoneController
    @StateObject private var model = ExtendedControlsModel()
    @State private var selection: Section? = .location

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                deviceBar
                Divider()
                panel
                Divider()
                resultBar
            }
        }
        .environmentObject(model)
        .frame(minWidth: 760, minHeight: 520)
        .onAppear { model.startWatching() }
        .task(id: phone.state == .running ? phone.deviceID : nil) {
            guard phone.state == .running, let id = phone.deviceID else { return }
            await model.refresh()
            if !Task.isCancelled, model.targets.contains(where: { $0.id == id }) {
                model.selected = id
            }
        }
        .onDisappear { model.stopWatching() }
    }

    @ViewBuilder
    private var panel: some View {
        switch selection {
        case .location: LocationPanel()
        case .network: NetworkPanel()
        case .appearance: AppearancePanel()
        case .statusBar: StatusBarPanel()
        case .push: PushPanel()
        case .privacy: PrivacyPanel()
        case .biometrics: BiometricsPanel()
        case .clipboard: ClipboardPanel()
        case .openURL: OpenURLPanel()
        case nil: ContentUnavailableView("Extended Controls", systemImage: "slider.horizontal.3")
        }
    }

    private var deviceBar: some View {
        HStack {
            Text("Device").foregroundStyle(.secondary)
            if model.targets.isEmpty {
                Text("None running. Start one in the phone window.").foregroundStyle(.secondary)
            } else {
                Picker("Device", selection: $model.selected) {
                    ForEach(model.targets) { target in
                        Text("\(target.name) (\(target.model))").tag(Optional(target.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 320)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var resultBar: some View {
        HStack(spacing: 8) {
            if model.busy { ProgressView().controlSize(.small) }
            if let result = model.result {
                Image(systemName: result.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(result.isError ? Color.orange : Color.green)
                Text(result.message).lineLimit(3).textSelection(.enabled)
            } else {
                Text("Nothing sent yet.").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}
