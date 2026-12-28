import EmulatorCore
import SwiftUI

enum DeviceManagerWindow {
    static let id = "devices"
}

/// The "Devices…" menu item (Window menu).
struct OpenDevicesButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Devices…") { openWindow(id: DeviceManagerWindow.id) }
            .keyboardShortcut("d", modifiers: [.command, .shift])
    }
}

/// The device manager: the list, and New, Rename, Duplicate, Erase and Delete.
struct DeviceManagerView: View {
    @EnvironmentObject private var phone: PhoneController
    @Environment(\.openWindow) private var openWindow
    @StateObject private var controller = DeviceManagerController()
    @State private var showingNew = false
    @State private var showingRuntimeHelp = false
    @State private var renaming: DeviceRow?
    @State private var pending: PendingAction?

    struct PendingAction: Identifiable {
        let row: DeviceRow
        let action: DeviceAction
        var id: String { "\(row.id)-\(action.rawValue)" }

        var title: String {
            action == .delete ? "Delete \(row.record.name)?" : "Erase \(row.record.name)?"
        }

        var detail: String {
            action == .delete
                ? "The simulator and everything on it are removed. This cannot be undone."
                : "All apps, data and settings on the device are removed. The device itself stays."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
            if let message = controller.message {
                Divider()
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .textSelection(.enabled)
            }
        }
        .frame(minWidth: 560, minHeight: 360)
        .task {
            controller.startWatching()
            await controller.refresh()
        }
        .sheet(isPresented: $showingNew) {
            NewDeviceSheet(controller: controller, showRuntimeHelp: $showingRuntimeHelp)
        }
        .sheet(isPresented: $showingRuntimeHelp) {
            RuntimeHelpSheet(controller: controller)
        }
        .sheet(item: $renaming) { row in
            RenameSheet(controller: controller, row: row)
        }
        .confirmationDialog(
            pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible, presenting: pending
        ) { action in
            Button(action.action == .delete ? "Delete" : "Erase", role: .destructive) {
                Task {
                    if action.action == .delete { await controller.delete(action.row) } else { await controller.erase(action.row) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.detail)
        }
    }

    private var toolbar: some View {
        HStack {
            Button { showingNew = true } label: { Label("New Device…", systemImage: "plus") }
            Button { Task { await controller.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            Spacer()
            if controller.busy { ProgressView().controlSize(.small) }
            Button("Get more runtimes…") { showingRuntimeHelp = true }
        }
        .padding(8)
        .disabled(controller.busy || phone.busy)
    }

    @ViewBuilder
    private var content: some View {
        if controller.rows.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Text(controller.loaded ? "No devices yet" : "Loading…").font(.title3)
                if controller.loaded {
                    Text("Press New Device to make an iPhone or iPad simulator.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            List(controller.rows) { row in
                DeviceRowView(
                    row: row, busy: controller.busy || phone.busy,
                    current: row.id == phone.deviceID,
                    onOpen: {
                        openWindow(id: WindowID.phone)
                        Task {
                            await phone.open(row.id)
                            await controller.refresh()
                        }
                    },
                    onStop: {
                        Task {
                            await phone.stop(row.id)
                            await controller.refresh()
                        }
                    },
                    onRename: { renaming = row },
                    onDuplicate: { Task { await controller.duplicate(row) } },
                    onErase: { pending = PendingAction(row: row, action: .erase) },
                    onDelete: { pending = PendingAction(row: row, action: .delete) })
            }
        }
    }
}

private struct DeviceRowView: View {
    let row: DeviceRow
    let busy: Bool
    let current: Bool
    let onOpen: () -> Void
    let onStop: () -> Void
    let onRename: () -> Void
    let onDuplicate: () -> Void
    let onErase: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            Image(systemName: row.record.spec.model.family == .pad ? "ipad" : "iphone")
                .font(.title2)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.record.name).font(.headline)
                Text(row.subtitle).font(.subheadline).foregroundStyle(.secondary)
                Text(row.statusText + (current ? " · In window" : ""))
                    .font(.caption).foregroundStyle(row.runtimeMissing ? Color.orange : Color.secondary)
                if let error = row.record.lastError {
                    Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2).help(error)
                }
            }
            Spacer()
            if let title = row.openTitle {
                Button(title, action: onOpen)
                    .buttonStyle(.bordered)
                    .disabled(busy)
            }
            if row.canStopInWindow {
                Button("Stop", action: onStop)
                    .buttonStyle(.bordered)
                    .disabled(busy)
            }
            Menu {
                action("Rename…", .rename, onRename)
                action("Duplicate", .duplicate, onDuplicate)
                action("Erase…", .erase, onErase)
                Divider()
                action("Delete…", .delete, onDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(busy)
        }
        .padding(.vertical, 4)
        .contextMenu {
            action("Rename…", .rename, onRename)
            action("Duplicate", .duplicate, onDuplicate)
            action("Erase…", .erase, onErase)
            Divider()
            action("Delete…", .delete, onDelete)
        }
    }

    private func action(_ title: String, _ kind: DeviceAction, _ run: @escaping () -> Void) -> some View {
        Button(title, action: run).disabled(busy || !row.actions.contains(kind))
    }
}

private struct NewDeviceSheet: View {
    @ObservedObject var controller: DeviceManagerController
    @Binding var showRuntimeHelp: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var model: DeviceModel?
    @State private var runtime: Runtime?
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Device").font(.title2)
            if let options = controller.options, !options.needsRuntime {
                Picker("Model", selection: $model) {
                    ForEach(options.models, id: \.identifier) { Text($0.name).tag(Optional($0)) }
                }
                Picker("iOS version", selection: $runtime) {
                    ForEach(options.runtimes, id: \.identifier) { Text($0.displayName).tag(Optional($0)) }
                }
                TextField("Name (optional)", text: $name)
            } else if controller.options != nil {
                Text("No iOS runtime is installed. A device needs one: it is the iOS version the simulator runs.")
            } else {
                Text("Xcode is not available, so the models and iOS versions cannot be listed. Install Xcode first.")
            }
            if let message = controller.message {
                Text(message).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Get more runtimes…") {
                    dismiss()
                    showRuntimeHelp = true
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create") {
                    guard let model, let runtime else { return }
                    Task {
                        if await controller.create(model: model, runtime: runtime, name: name) { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model == nil || runtime == nil || controller.busy)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            controller.message = nil
            model = model ?? controller.options?.defaultModel
            runtime = runtime ?? controller.options?.defaultRuntime
        }
    }
}

private struct RenameSheet: View {
    @ObservedObject var controller: DeviceManagerController
    let row: DeviceRow
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Device").font(.title2)
            TextField("Name", text: $name)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.busy)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { name = row.record.name }
    }

    private func save() {
        Task {
            if await controller.rename(row, to: name) { dismiss() }
        }
    }
}

private struct RuntimeHelpSheet: View {
    @ObservedObject var controller: DeviceManagerController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(RuntimeHelp.title).font(.title2)
            Text("A device runs one iOS version, called a runtime. Runtimes come with Xcode, so more of them are added there, not here.")
            Text(RuntimeHelp.explanation).textSelection(.enabled)
            Text("Or in a terminal: \(RuntimeHelp.command)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Button("Open Xcode") { controller.openXcode() }
                Button("Refresh") { Task { await controller.refresh() } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
