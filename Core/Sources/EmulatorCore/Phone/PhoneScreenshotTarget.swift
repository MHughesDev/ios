import Foundation

/// A screenshot belongs to the screen that was selected when the person
/// requested it. Reopening the same simulator starts a different screen.
public struct PhoneScreenshotTarget: Equatable, Sendable {
    private let deviceID: UUID
    private let screenID: UUID

    public init(deviceID: UUID, screenID: UUID) {
        self.deviceID = deviceID
        self.screenID = screenID
    }

    public func isCurrent(_ current: Self?) -> Bool {
        !Task.isCancelled && current == self
    }

    /// Both the frame request and the modal save panel can let another
    /// screen take over. Keep the last check and the write on the main actor.
    @MainActor
    public func save(
        current: () -> Self?,
        capture: @MainActor (UUID) async throws -> Data,
        destination: () -> URL?
    ) async throws -> URL? {
        guard isCurrent(current()) else { return nil }
        let png = try await capture(deviceID)
        guard isCurrent(current()), let url = destination(), isCurrent(current()) else { return nil }
        try png.write(to: url)
        return url
    }
}
