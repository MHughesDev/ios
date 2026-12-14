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
ios-emulator --version     # ios-emulator 0.1.0 devicelab-emu/1
ios-emulator --protocols   # {"name":...,"protocols":["devicelab-emu/1"]}
ios-emulator --headless --data-dir D   # serves devicelab-emu/1 on 127.0.0.1; token from DEVICELAB_EMU_TOKEN or --token-file; exits 2 without one
```

Headless mode serves DeviceLab's host contract, `devicelab-emu/1`: loopback only, a per-run token, JSON lines.
The protocol is specified in DeviceLab (`docs/api/emulator-protocol.md`). The conformance vectors DeviceLab publishes are
vendored in `Core/conformance/` (pinned SHA, `Core/scripts/fetch-conformance.sh`) and played in CI against a fake backend
(`swift test --package-path Core`). Declared capabilities: `input_touch`, `input_key`, `input_text`, `input_button`;
screens: `frames` (JPEG). Snapshots, rotation, display changes and the extended controls are not offered.

Devices are kept in `~/Library/Application Support/iOS Emulator/Devices`, one JSON file each
(`IOS_EMULATOR_HOME` overrides the base directory).

## The simulator backend (CoreSimulator core)

`RealSimulatorBackend` (in `EmulatorCore`) is the real `SimulatorBackend`. It is headless: it runs `xcrun simctl` and
`xcrun xcodebuild` and never opens Simulator.app.

| Part | How |
| --- | --- |
| Devices | `simctl create`, `boot`, `shutdown`, `erase`, `delete` in a **private device set**, `xcrun simctl --set <data dir>/DeviceSet` (`EmulatorPaths.deviceSet`). The set sits under the emulator's data directory, so the emulator's simulators never show up in Xcode's list and none of the user's is touched. `IOS_EMULATOR_HOME` moves the data directory. |
| Catalog | `simctl list -j runtimes` (iOS, available, newest first) and `devicetypes` (iPhone and iPad). |
| Apps | `simctl install` of a `.app` bundle, `launch`, `terminate`. Bundle identifiers are checked before they become arguments. |
| Frames and input | The `CoreSimulatorBridge` module (below). Without it, or on an unsupported Xcode, frames fall back to `simctl io screenshot` (a few frames a second) and input fails with a clear error. |
| Readiness | See below. |

### Readiness and the lifecycle

`start` boots the device (`simctl boot`, then `simctl bootstatus`, which waits for the boot to finish), starts the UI
runner if its build is found, and then `DeviceManager` polls `readiness`:

| Stage | What is up | Lifecycle |
| --- | --- | --- |
| booted | the simulator booted | `starting` |
| SpringBoard | SpringBoard is in the simulator's launchd | `starting`, or `running` when no runner is required |
| runner | the runner answers `hello` on `127.0.0.1:<port>` | `running` |

If SpringBoard does not come up within the policy's timeout (default 120 s) the device is `error`. If SpringBoard is up
but the runner (when its build exists) does not answer in time, the device is `running` and then `quarantined`
(failed its health check): the screen and input still work, and `start` from `quarantined` tries again.

### Private API: one module, one version guard

All use of CoreSimulator's and SimulatorKit's private API is in `Core/Sources/CoreSimulatorBridge`, ported from
DeviceLab's parked `ios_sim` helper. It compiles only on macOS (its sources are wrapped in `#if os(macOS)`) and is
built and tested in the `app-macos` CI job. No other module imports a private type: the rest sees
`SimulatorIOSession`.

- **Version guard.** `XcodeSupport.check` runs before any private framework is loaded. Outside Xcode 15 to 26 it throws
  `BackendError.unsupportedXcode` ("unsupported Xcode version: ..."), and `simctl` device control keeps working.
- **No crash on change.** Nothing private is linked. Frameworks are `dlopen`ed, classes come from `NSClassFromString`,
  each method is checked with `class_respondsToSelector`, and C functions come from `dlsym`. A missing piece throws
  `BackendError.unavailable` naming it.
- **Frames.** The display port's IOSurface, encoded as JPEG or PNG with ImageIO.
- **Input.** `SimDeviceLegacyHIDClient` sending Indigo HID messages: touch (0...1 fractions of the screen), USB HID keyboard
  usages, and the hardware buttons (home, lock, side, Siri, Apple Pay; volume is experimental).

### Where the runner build is found

The runner is built by `runner/scripts/build-release.sh` (or the **Runner release** workflow). The archive
(`devicelab-ios-runner-<version>-iphonesimulator.zip`) must be **unpacked** (`ditto -x -k <zip> <dir>`): the emulator
needs the directory with `manifest.json`, `DeviceLabRunner.xctestrun` and `Release-iphonesimulator/*.app`. It looks, in
order, in:

1. `$IOS_EMULATOR_RUNNER`: the unpacked directory;
2. `<data dir>/Runner`: the unpacked directory, or a folder of several (the newest version wins);
3. `<app bundle>/Contents/Resources/Runner`, where the shipped app will carry it;
4. a checkout's `runner/build/stage/devicelab-ios-runner-*-iphonesimulator`, which `build-release.sh` leaves behind
   (pass the checkout to `RunnerArtifact.locate(checkout:)`).

The manifest must name `devicelab-guest/1` and a `.xctestrun` inside the directory. On each boot the emulator installs
the runner's `.app` bundles into the device (`simctl install`), writes a private copy of the `.xctestrun` (mode 0600,
`__TESTROOT__` resolved, a fresh port and a 192-bit token in the test target's `EnvironmentVariables`), and runs
`xcodebuild test-without-building` against the device. If no build is found the runner is optional: devices are ready at
SpringBoard. `RunnerEndpoint` (port and token) is what `guest_connect` hands to DeviceLab in IOS-E3.

### Tests

The Core tests run `RealSimulatorBackend` through the real process runner against a scripted fake `xcrun`
(`Core/Tests/EmulatorCoreTests/Fixtures/fake-xcrun`), so they run on Linux. The `app-macos` job additionally runs real
`simctl` in a temporary private set and loads the private frameworks on the runner's Xcode. Booting a simulator,
real frames and real taps are checked by a person on a Mac.

## The UI runner

[`runner/`](runner/README.md) is installed into each simulator and gives DeviceLab the accessibility tree with
screen bounds, tap, type, swipe, app launch and terminate, and system alerts, over `devicelab-guest/1`
([guest-protocol.md](https://github.com/MHughesDev/device_lab/blob/master/docs/api/guest-protocol.md)). It is
released as a pinned simulator build by the **Runner release** workflow on a `runner-v<version>` tag. Its protocol
core is tested with `swift test --package-path runner/GuestProtocol`.

Apache-2.0. No affiliation with Apple.
