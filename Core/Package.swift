// swift-tools-version:5.9
// The iOS Emulator's core (DeviceLab ADR-0030, "one core per emulator"): the device spec, the lifecycle, the device
// records and the simulator backend behind one protocol. The app window (App/IOSEmulator.xcodeproj) and the headless
// `ios-emulator` binary are both clients of this package, so simulator logic is written once.
//
// The pure logic is Foundation only and builds and tests on Linux (CI: swift:6.0-noble). Code that needs
// CoreSimulator or AppKit is guarded with `#if os(macOS)` / `#if canImport(...)`.
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EmulatorCore", targets: ["EmulatorCore"]),
        .library(name: "CoreSimulatorBridge", targets: ["CoreSimulatorBridge"]),
        .executable(name: "ios-emulator", targets: ["IOSEmulatorCLI"]),
    ],
    targets: [
        .target(name: "EmulatorCore"),
        // The only module that touches CoreSimulator's and SimulatorKit's private API: simulator screen and input.
        // Its sources are wrapped in `#if os(macOS)`, so it compiles to nothing on Linux. See ../README.md.
        .target(name: "CoreSimulatorBridge", dependencies: ["EmulatorCore"]),
        .executableTarget(
            name: "IOSEmulatorCLI",
            dependencies: [
                "EmulatorCore",
                .target(name: "CoreSimulatorBridge", condition: .when(platforms: [.macOS])),
            ]),
        .testTarget(name: "EmulatorCoreTests", dependencies: ["EmulatorCore"], exclude: ["Fixtures"]),
        .testTarget(name: "CoreSimulatorBridgeTests", dependencies: ["CoreSimulatorBridge", "EmulatorCore"]),
    ]
)
