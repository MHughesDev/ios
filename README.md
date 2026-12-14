# iOS Emulator

A Mac app that runs real iOS in its own window, the way the Android Emulator runs Android: a frameless phone you can
move around the screen, a side toolbar (rotate, home, lock, volume, screenshot, shake), extended controls and a
device manager. It drives Apple's iOS Simulator headless through CoreSimulator and never opens Simulator.app.

- **macOS only.** iOS runs nowhere but a Mac. You need Xcode and at least one iOS runtime installed with it
  (Xcode > Settings > Components). The emulator downloads no runtimes and changes no Xcode settings.
- **Its own window** when you open it, with its own settings and devices.
- **A headless mode for [DeviceLab](https://github.com/MHughesDev/device_lab).** `ios-emulator --headless` runs the
  same core without a window. DeviceLab uses it as its iOS option and shows the screen in its own UI
  ([ADR-0030](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0030-apple-emulators-as-standalone-products.md)).

**Status: skeleton (IOS-E1).** The windows are placeholders, the toolbar buttons do nothing yet and no simulator
boots: the core has a stub backend only. The app target has not been run by hand; CI builds it on macOS. The work
ahead is DeviceLab's [Apple emulators plan](https://github.com/MHughesDev/device_lab/blob/master/docs/roadmap/apple-emulators-plan.md),
items IOS-E2 to IOS-E7.

## Layout

| Path | What |
| --- | --- |
| `Core/` | Swift package, the emulator's one core. `EmulatorCore`: the device spec (model, iOS runtime, display and scale, a resources note), the lifecycle in DeviceLab's words, device records on disk, the `SimulatorBackend` protocol with a stub, and `DeviceManager`, which the window and headless mode both go through. Also the `ios-emulator` executable. The pure logic is Foundation only and is tested on Linux. |
| `App/` | `IOSEmulator.xcodeproj`, the SwiftUI macOS app (macOS 14 or later, Xcode 16). It links `EmulatorCore` as a local package. Windows: the frameless phone with its side toolbar, and Extended Controls. |
| `runner/` | The iOS UI runner: one long-running XCUITest inside each simulator that serves DeviceLab's guest protocol, `devicelab-guest/1`. See [runner/README.md](runner/README.md). |

## Building

Core, on macOS or Linux (Swift 5.9 or later):

```sh
swift build --package-path Core
swift test --package-path Core
Core/.build/debug/ios-emulator --version
```

The app, on a Mac with Xcode 16:

```sh
open App/IOSEmulator.xcodeproj    # or:
xcodebuild build -project App/IOSEmulator.xcodeproj -scheme IOSEmulator -destination 'platform=macOS'
```

The app cannot be built on Linux; CI builds it on a macOS runner.

## Headless mode

```sh
ios-emulator --version     # ios-emulator 0.1.0 devicelab-emu/1 (not implemented)
ios-emulator --headless    # exits 69: the control endpoint is not implemented yet
```

Headless mode will serve DeviceLab's host contract, `devicelab-emu/1`: loopback only, a per-run token, JSON lines.
That protocol is being specified in DeviceLab (`docs/api/emulator-protocol.md`, plan item DL-E1); this repository
implements it in IOS-E3 against the conformance vectors DeviceLab publishes. Until then `EmulatorControlServer` is a
named stub.

Devices are kept in `~/Library/Application Support/iOS Emulator/Devices`, one JSON file each
(`IOS_EMULATOR_HOME` overrides the base directory).

## The UI runner

[`runner/`](runner/README.md) is installed into each simulator and gives DeviceLab the accessibility tree with
screen bounds, tap, type, swipe, app launch and terminate, and system alerts, over `devicelab-guest/1`
([guest-protocol.md](https://github.com/MHughesDev/device_lab/blob/master/docs/api/guest-protocol.md)). It is
released as a pinned simulator build by the **Runner release** workflow on a `runner-v<version>` tag. Its protocol
core is tested with `swift test --package-path runner/GuestProtocol`.

Apache-2.0. No affiliation with Apple.
