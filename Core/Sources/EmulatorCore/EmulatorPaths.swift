import Foundation

/// Where the emulator keeps its data. The device records and the private CoreSimulator device set both live under
/// one data directory, so removing the directory removes every simulator the emulator made.
///
/// - macOS: `~/Library/Application Support/iOS Emulator`
/// - elsewhere (tests, CI): `$XDG_DATA_HOME/ios-emulator`, or `~/.local/share/ios-emulator`
/// - `IOS_EMULATOR_HOME`, when set, replaces the data directory on any OS.
public struct EmulatorPaths: Sendable, Equatable {
    public let dataDirectory: URL
    /// Names are capitalised on macOS and when `IOS_EMULATOR_HOME` chooses the directory, lower case elsewhere.
    private let capitalised: Bool

    public init(dataDirectory: URL, capitalised: Bool = true) {
        self.dataDirectory = dataDirectory
        self.capitalised = capitalised
    }

    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> EmulatorPaths {
        if let home = environment["IOS_EMULATOR_HOME"], !home.isEmpty {
            return EmulatorPaths(dataDirectory: URL(fileURLWithPath: home, isDirectory: true))
        }
        #if os(macOS)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return EmulatorPaths(dataDirectory: support.appendingPathComponent("iOS Emulator", isDirectory: true))
        #else
        let base: URL
        if let xdg = environment["XDG_DATA_HOME"], !xdg.isEmpty {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/share", isDirectory: true)
        }
        return EmulatorPaths(
            dataDirectory: base.appendingPathComponent("ios-emulator", isDirectory: true), capitalised: false)
        #endif
    }

    /// The device records (`DeviceStore`).
    public var devices: URL { child("Devices", "devices") }
    /// The private CoreSimulator device set: every simulator is made with `simctl --set <this directory>`, so none
    /// appears in Xcode or in Simulator.app's own list, and none of the user's simulators is touched.
    public var deviceSet: URL { child("DeviceSet", "device-set") }
    /// An unpacked UI runner release the user put there (see `RunnerArtifact.locate`).
    public var runnerDirectory: URL { child("Runner", "runner") }
    /// Per-run private files (the runner's `.xctestrun` copy with its token).
    public var runDirectory: URL { child("Run", "run") }

    private func child(_ upper: String, _ lower: String) -> URL {
        dataDirectory.appendingPathComponent(capitalised ? upper : lower, isDirectory: true)
    }
}
