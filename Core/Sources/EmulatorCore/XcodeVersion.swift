import Foundation

/// An installed Xcode, read from `xcodebuild -version`:
///
///     Xcode 16.4
///     Build version 16F6
public struct XcodeVersion: Equatable, Hashable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int
    public var build: String?

    public init(major: Int, minor: Int = 0, patch: Int = 0, build: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.build = build
    }

    /// Nil when the text is not `xcodebuild -version` output.
    public static func parse(_ text: String) -> XcodeVersion? {
        var version: XcodeVersion?
        var build: String?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Xcode ") {
                let numbers = line.dropFirst("Xcode ".count).split(separator: " ").first ?? ""
                let parts = numbers.split(separator: ".").map { Int($0) }
                guard let first = parts.first, let major = first, parts.allSatisfy({ $0 != nil }) else { return nil }
                version = XcodeVersion(
                    major: major, minor: parts.count > 1 ? parts[1] ?? 0 : 0, patch: parts.count > 2 ? parts[2] ?? 0 : 0)
            } else if line.hasPrefix("Build version ") {
                build = String(line.dropFirst("Build version ".count))
            }
        }
        version?.build = build
        return version
    }

    public var description: String {
        var text = "\(major).\(minor)"
        if patch != 0 { text += ".\(patch)" }
        if let build { text += " (\(build))" }
        return text
    }
}

/// The version guard for the private CoreSimulator and SimulatorKit APIs (frames and input).
///
/// The private APIs have no stability promise, so they are used only on Xcode versions this code has been written for.
/// On any other version the guard refuses before a private framework is loaded, with `BackendError.unsupportedXcode`,
/// and the device control that goes through public `simctl` keeps working.
///
/// The bridge also checks every private class, method and symbol before it uses one (`CoreSimulatorBridge`), so a
/// supported Xcode whose private API changed in a point release fails the same way instead of crashing.
public enum XcodeSupport {
    /// Xcode 15 to 26. Xcode 16.4 is the version CI builds with; the rest follows from the API being the one
    /// Meta's `idb_companion` has used across those releases. Raise the upper bound only after a check on a Mac.
    public static let supportedMajors: ClosedRange<Int> = 15...26

    public static func check(_ version: XcodeVersion?) throws {
        guard let version else {
            throw BackendError.unsupportedXcode("the Xcode version could not be read (is Xcode installed and selected?)")
        }
        guard supportedMajors.contains(version.major) else {
            throw BackendError.unsupportedXcode(
                "Xcode \(version); the simulator screen and input need Xcode \(supportedMajors.lowerBound) to "
                    + "\(supportedMajors.upperBound)")
        }
    }
}
