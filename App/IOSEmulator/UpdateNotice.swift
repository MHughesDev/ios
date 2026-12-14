import AppKit
import EmulatorCore
import Foundation

/// The update check's `HTTPSource`: one GET with `URLSession`. Nothing is written to disk.
struct URLSessionSource: HTTPSource {
    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResult {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("ios-emulator/\(EmulatorVersion.current)", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return HTTPResult(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

/// App > Check for Updates…: asks GitHub for the latest release and shows a notice. When a newer one exists the
/// notice can open its release page in the browser. The app never downloads or installs an update itself.
@MainActor
enum UpdateNotice {
    private static var checking = false

    static func run() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            defer { checking = false }
            show(await UpdateChecker(source: URLSessionSource()).check())
        }
    }

    private static func show(_ status: UpdateStatus) {
        let alert = NSAlert()
        switch status {
        case .upToDate(let version):
            alert.messageText = "iOS Emulator is up to date"
            alert.informativeText = "You have version \(version), the latest release."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        case .failed(let reason):
            alert.messageText = "Could not check for updates"
            alert.informativeText = "\(reason). Try again later."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
        case .available(let current, let latest):
            alert.messageText = "iOS Emulator \(latest.version) is available"
            alert.informativeText =
                "You have version \(current). Open the release page to download it; nothing is installed for you."
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(latest.pageURL) }
        }
    }
}
