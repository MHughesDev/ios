import EmulatorCore
import Foundation

enum Fixtures {
    static let spec = DeviceSpec(
        model: StubSimulatorBackend.defaultCatalog.models[0],
        runtime: StubSimulatorBackend.defaultCatalog.runtimes[0],
        display: Display(widthPixels: 1179, heightPixels: 2556, scale: 3)
    )

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ios-emulator-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
