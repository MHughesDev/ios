// `ios-emulator`: the iOS Emulator without its window, for DeviceLab (ADR-0030). Headless mode serves
// `devicelab-emu/1` (DeviceLab's docs/api/emulator-protocol.md) and is a client of the same core as the app
// (EmulatorCore.DeviceManager).
import EmulatorCore
import Foundation
#if os(macOS)
import CoreSimulatorBridge
#endif

func printError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func printOut(_ line: String) {
    print(line)
    fflush(stdout)
}

switch EmulatorCommand.parse(Array(CommandLine.arguments.dropFirst())) {
case .version:
    print(EmulatorCommand.versionLine)
case .help:
    print(EmulatorCommand.usage)
case .protocols:
    print(EmulatorCommand.protocolsLine)
case .checkBundledRunner:
    do {
        let artifact = try RunnerArtifact.bundled()
        printOut(artifact.manifest.version)
    } catch {
        printError("ios-emulator: \(error)")
        exit(LaunchStatus.cannotStart)
    }
case .usageError(let message):
    printError("ios-emulator: \(message)")
    printError(EmulatorCommand.usage)
    exit(LaunchStatus.usage)
case .headless(let options):
    let status = await HeadlessLauncher.run(
        options: options, environment: ProcessInfo.processInfo.environment, output: { printOut($0) },
        error: { printError("ios-emulator: \($0)") },
        makeBackend: { paths in
            #if os(macOS)
            // The bridge for frames and input, the UI runner when its build is found, a private device set.
            return SimulatorBridge.makeBackend(paths: paths)
            #else
            // Off a Mac there is no simulator: the stub boots nothing (the protocol is still served, for CI).
            return StubSimulatorBackend()
            #endif
        })
    exit(status)
}
