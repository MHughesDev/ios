import Foundation

/// The target, editable clipboard and result shown together in Extended Controls.
/// Each selection owns its requests, even if someone switches back to the same device.
public struct ExtendedControlSession: Sendable {
    public struct Request: Equatable, Sendable {
        public let deviceID: UUID
        private let id = UUID()

        fileprivate init(deviceID: UUID) { self.deviceID = deviceID }
    }

    public struct Report: Equatable, Sendable {
        public let message: String
        public let isError: Bool

        public init(message: String, isError: Bool) {
            self.message = message
            self.isError = isError
        }
    }

    public private(set) var deviceID: UUID?
    public private(set) var pending: Request?
    public private(set) var clipboardText = ""
    public let editorID = UUID()
    public var report: Report?

    public init() {}

    public mutating func select(_ deviceID: UUID?) {
        guard self.deviceID != deviceID else { return }
        self = Self()
        self.deviceID = deviceID
    }

    public mutating func editClipboard(_ text: String, from editor: UUID) {
        guard editor == editorID else { return }
        clipboardText = text
    }

    public mutating func begin() -> Request? {
        guard let deviceID, pending == nil else { return nil }
        let request = Request(deviceID: deviceID)
        pending = request
        return request
    }

    /// A nil update leaves the user's draft untouched. An empty clipboard read
    /// supplies an empty string so that old text cannot be sent by mistake.
    public mutating func finish(_ request: Request, report: Report, clipboard: String? = nil) {
        guard request == pending else { return }
        pending = nil
        self.report = report
        if let clipboard { clipboardText = clipboard }
    }
}
