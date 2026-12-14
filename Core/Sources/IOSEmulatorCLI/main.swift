// `ios-emulator`: the iOS Emulator without its window, for DeviceLab (ADR-0030). Headless mode is a client of the
// same core as the app (EmulatorCore.DeviceManager).
import EmulatorCore
import Foundation
#if os(macOS)
import CoreSimulatorBridge
#endif

func printError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

// sysexits(3)
let exitUsage: Int32 = 64
let exitUnavailable: Int32 = 69

switch EmulatorCommand.parse(Array(CommandLine.arguments.dropFirst())) {
case .version:
    print(EmulatorCommand.versionLine)
case .help:
    print(EmulatorCommand.usage)
case .usageError(let message):
    printError("ios-emulator: \(message)")
    printError(EmulatorCommand.usage)
    exit(exitUsage)
case .headless:
    #if os(macOS)
    let backend: any SimulatorBackend = SimulatorBridge.makeBackend()
    #else
    let backend: any SimulatorBackend = StubSimulatorBackend()
    #endif
    let manager = DeviceManager(store: .userDefault(), backend: backend)
    do {
        try await EmulatorControlServer(manager: manager).serve()
    } catch {
        printError("ios-emulator: \(error)")
        exit(exitUnavailable)
    }
}
