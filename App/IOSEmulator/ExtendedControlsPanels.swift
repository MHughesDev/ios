import EmulatorCore
import SwiftUI

/// One panel per control. Each reads its fields, calls one method of `ExtendedControlsModel` and shows nothing else:
/// what the control does is in EmulatorCore, and `devicelab-emu/1` calls the same methods.

/// The frame every panel sits in: a title, a short explanation, the controls, and what the control cannot do.
private struct PanelFrame<Content: View>: View {
    let title: String
    let summary: String
    var limits: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title2).bold()
                Text(summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                content
                if let limits {
                    Divider()
                    Label(limits, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Location

struct LocationPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel
    @State private var latitude = "37.3349"
    @State private var longitude = "-122.0090"
    @State private var speed = Route.presets[3].metersPerSecond

    var body: some View {
        PanelFrame(
            title: "Location", summary: "Put the device at a point, or play a GPX route at a speed.",
            limits: "simctl sets latitude and longitude only: there is no altitude, accuracy or heading. A route longer than "
                + "\(Route.maxWaypoints) points is thinned evenly."
        ) {
            GroupBox("A point") {
                HStack {
                    TextField("Latitude", text: $latitude).frame(width: 120)
                    TextField("Longitude", text: $longitude).frame(width: 120)
                    Button("Set location") { model.setLocation(latitude: latitude, longitude: longitude) }
                    Button("Clear") { model.clearLocation() }
                }
                .padding(6)
            }
            GroupBox("A route") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Choose GPX file…") { model.chooseRouteFile() }
                        Text(model.loadedRouteName.map { "\($0): \(model.loadedRoute.count) points" } ?? "No route loaded")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Picker("Speed", selection: $speed) {
                            ForEach(Route.presets) { preset in
                                Text("\(preset.name) (\(Coordinate.format(preset.metersPerSecond)) m/s)").tag(preset.metersPerSecond)
                            }
                        }
                        .frame(width: 260)
                        Button("Play route") { model.playRoute(speed: speed) }
                            .disabled(model.loadedRoute.count < 2)
                    }
                }
                .padding(6)
            }
        }
    }
}

// MARK: Network

struct NetworkPanel: View {
    var body: some View {
        PanelFrame(
            title: "Network conditions",
            summary: "Not available. " + NetworkConditions.reason
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What you can do instead").font(.headline)
                ForEach(NetworkConditions.alternatives, id: \.self) { text in
                    Label(text, systemImage: "arrow.right.circle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("DeviceLab sees the same: this emulator does not offer set_network.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: Appearance

struct AppearancePanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel
    @State private var appearance = Appearance.light
    @State private var contrast = false

    var body: some View {
        PanelFrame(
            title: "Appearance", summary: "Light or dark mode, and increased contrast.",
            limits: "Increased contrast is in this window only: devicelab-emu/1's set_appearance takes light or dark."
        ) {
            Picker("Appearance", selection: $appearance) {
                Text("Light").tag(Appearance.light)
                Text("Dark").tag(Appearance.dark)
            }
            .pickerStyle(.segmented)
            .frame(width: 240)
            .onChange(of: appearance) { _, new in model.setAppearance(new) }
            Toggle("Increase contrast", isOn: $contrast)
                .onChange(of: contrast) { _, new in model.setIncreasedContrast(new) }
        }
    }
}

// MARK: Status bar and battery

struct StatusBarPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel
    @State private var useTime = true
    @State private var time = "9:41"
    @State private var useNetwork = false
    @State private var dataNetwork = "5g"
    @State private var useWifi = false
    @State private var wifiBars = 3
    @State private var useCellular = false
    @State private var cellularBars = 4
    @State private var useOperator = false
    @State private var operatorName = "DeviceLab"
    @State private var batteryLevel = 100.0
    @State private var batteryState = BatteryState.discharging

    var body: some View {
        PanelFrame(
            title: "Battery and status bar", summary: "Override what the status bar shows, for screenshots and layout checks.",
            limits: "This changes the status bar only. The simulator has no battery: apps that read the battery level or "
                + "state do not see it. Overrides persist until cleared or the device is erased."
        ) {
            GroupBox("Battery") {
                HStack {
                    Slider(value: $batteryLevel, in: 0...100, step: 1).frame(width: 200)
                    Text("\(Int(batteryLevel))%").monospacedDigit().frame(width: 44)
                    Picker("", selection: $batteryState) {
                        ForEach(BatteryState.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    Button("Apply") { model.setBattery(level: Int(batteryLevel), state: batteryState) }
                }
                .padding(6)
            }
            GroupBox("Status bar") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Toggle("Time", isOn: $useTime).frame(width: 130, alignment: .leading)
                        TextField("9:41", text: $time).frame(width: 140).disabled(!useTime)
                    }
                    HStack {
                        Toggle("Data network", isOn: $useNetwork).frame(width: 130, alignment: .leading)
                        Picker("", selection: $dataNetwork) {
                            ForEach(StatusBarOverride.dataNetworks, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().frame(width: 140).disabled(!useNetwork)
                    }
                    HStack {
                        Toggle("Wi-Fi bars", isOn: $useWifi).frame(width: 130, alignment: .leading)
                        Stepper("\(wifiBars)", value: $wifiBars, in: 0...3).disabled(!useWifi)
                    }
                    HStack {
                        Toggle("Cellular bars", isOn: $useCellular).frame(width: 130, alignment: .leading)
                        Stepper("\(cellularBars)", value: $cellularBars, in: 0...4).disabled(!useCellular)
                    }
                    HStack {
                        Toggle("Operator", isOn: $useOperator).frame(width: 130, alignment: .leading)
                        TextField("Carrier", text: $operatorName).frame(width: 140).disabled(!useOperator)
                    }
                    HStack {
                        Button("Apply override") {
                            model.overrideStatusBar(
                                StatusBarOverride(
                                    time: useTime ? time : nil, dataNetwork: useNetwork ? dataNetwork : nil,
                                    wifiBars: useWifi ? wifiBars : nil, cellularBars: useCellular ? cellularBars : nil,
                                    operatorName: useOperator ? operatorName : nil))
                        }
                        Button("Clear all overrides") { model.clearStatusBar() }
                    }
                }
                .padding(6)
            }
        }
    }
}

// MARK: Push

struct PushPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel
    @State private var bundleID = "com.apple.mobilesafari"
    @State private var payload = PushPayload.sample

    var body: some View {
        PanelFrame(
            title: "Push notifications", summary: "Deliver a notification to an installed app, as if from APNs.",
            limits: "The payload must hold an \"aps\" object and be at most \(PushPayload.maxBytes) bytes. The app must be "
                + "installed; the simulator shows the banner when the app is allowed to notify."
        ) {
            TextField("Bundle identifier", text: $bundleID).frame(maxWidth: 360)
            TextEditor(text: $payload)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 160)
                .border(Color.secondary.opacity(0.4))
            Button("Send") { model.push(bundleID: bundleID, payload: payload) }
        }
    }
}

// MARK: Privacy

struct PrivacyPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel
    @State private var bundleID = "com.apple.mobilesafari"
    @State private var service = PrivacyService.location

    var body: some View {
        PanelFrame(
            title: "Privacy permissions", summary: "Grant, revoke or reset an app's permission without the prompt.",
            limits: "The app must be installed. Reset returns the permission to \"ask again\"; All services applies to every "
                + "permission simctl knows. Camera and notifications are not settable with simctl."
        ) {
            TextField("Bundle identifier", text: $bundleID).frame(maxWidth: 360)
            Picker("Service", selection: $service) {
                ForEach(PrivacyService.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .frame(maxWidth: 360)
            HStack {
                Button("Grant") { model.setPermission(bundleID: bundleID, service: service, action: .grant) }
                Button("Revoke") { model.setPermission(bundleID: bundleID, service: service, action: .revoke) }
                Button("Reset") { model.setPermission(bundleID: bundleID, service: service, action: .reset) }
            }
        }
    }
}

// MARK: Biometrics

struct BiometricsPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel

    var body: some View {
        let kind = model.target?.biometric.title ?? "Face ID or Touch ID"
        PanelFrame(
            title: "Biometrics", summary: "\(kind): enrol, then send a matching or a non-matching face or finger.",
            limits: "Done the way Simulator.app does it, with notifications sent into the simulator. These are not public "
                + "API and may change with Xcode: if nothing happens after an Xcode update, that is why. The model decides "
                + "Face ID or Touch ID."
        ) {
            HStack {
                Button("Enrol") { model.biometric(.enroll) }
                Button("Unenrol") { model.biometric(.unenroll) }
            }
            HStack {
                Button("Matching") { model.biometric(.match) }
                Button("Not matching") { model.biometric(.nonmatch) }
            }
        }
    }
}

// MARK: Clipboard

struct ClipboardPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel

    var body: some View {
        let editor = model.session.editorID
        let field = model.clipboardField
        return PanelFrame(
            title: "Clipboard", summary: "Move text between the Mac's clipboard and the simulator's, in both directions.",
            limits: "Text only, up to 1 MiB. Switching devices or closing Extended Controls clears this field."
        ) {
            TextEditor(text: field)
                .id(editor)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 120)
                .border(Color.secondary.opacity(0.4))
            HStack {
                Button("Mac clipboard → field") { field.wrappedValue = model.macClipboard ?? "" }
                Button("Field → simulator") {
                    guard editor == model.session.editorID else { return }
                    model.writeClipboard(field.wrappedValue)
                }
            }
            HStack {
                Button("Simulator → field") {
                    guard editor == model.session.editorID else { return }
                    model.readClipboard()
                }
                Button("Field → Mac clipboard") {
                    guard editor == model.session.editorID else { return }
                    model.copyToMac(field.wrappedValue)
                }
            }
        }
    }
}

// MARK: Open URL

struct OpenURLPanel: View {
    @EnvironmentObject private var model: ExtendedControlsModel
    @State private var url = "https://example.com"

    var body: some View {
        PanelFrame(
            title: "Open URL", summary: "Open a web link, or an app's URL scheme, on the device.",
            limits: "Universal links open in the app that claims them. A scheme no installed app handles shows the system's error."
        ) {
            HStack {
                TextField("https://…", text: $url).frame(maxWidth: 420)
                Button("Open") { model.openURL(url) }
            }
        }
    }
}
