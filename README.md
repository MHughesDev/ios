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

**Releases (IOS-E7): a tagged build is a dmg with the app and the headless command; see [Releases](#releases).**

**Status: desktop app with an unverified live simulator path.** CI builds the app and renders sample screens.
Test a packaged build on a Mac with Xcode before relying on the live screen, input or automation.

## Using the desktop app

1. Open the app after installing a simulator runtime in Xcode. On first use it creates a default phone.
2. Choose **Window → Devices** or use the devices button. Create an iPhone or iPad and choose **Start** to open it.
   **Open** switches to a running simulator. The previous device keeps running until you choose **Stop**.
   The app remembers the last device you opened. DeviceLab manages its own devices separately.
3. Use **Retry** after a failed boot or an automation error. If a runtime is missing, choose **Get more runtimes**,
   install it in Xcode and refresh Devices. The standalone app uses the simulator directly. Only headless DeviceLab sessions start the XCUITest runner.
4. Drag the bezel to move the phone. Choose **Device → Enter Full Screen** (Control-Command-F) or the diagonal arrows
   for a centered screen with black margins. Press Escape to return to the original window and scale.
5. In **Window → Extended Controls**, confirm the target device before changing a setting. See the control limits below.

### Running your own app

Build your project in Xcode with an iOS Simulator destination. Start the desired local device and choose
**File → Install and Launch App…**. Select the resulting simulator `.app` and confirm the device name in the picker.
An existing copy with the same bundle identifier may be replaced. Only install trusted apps.
Device builds, IPA archives, macOS apps and DeviceLab-managed sessions are excluded from this action.
The simulator makes the final runtime and architecture checks.

## The phone window

| Part | How |
| --- | --- |
| Window | Frameless and transparent, dragged by the bezel. The pin button (or Device > Always on Top) floats it above other windows. |
| Skins | Original shapes drawn in SwiftUI, never Apple's images: home button (iPhone SE), notch, Dynamic Island, and tablets with or without a home button. `SkinCatalog` picks one from the model's name; sizes are DeviceLab's DL-15 profiles (`DisplayCatalog`), and the first frame's real size wins. |
| Screen | `DeviceManager.frame` polled at about 20 frames a second (`FramePacer`, backing off while the device boots), asked at the window's pixel width, drawn unsmoothed when pixel-accurate. |
| Scale | 50%, 75%, 100% of the device's point size, or pixel-accurate (one simulator pixel on one Mac pixel). |
| Rotation | The skin and picture turn with an animation and the window resizes. **Backend gap:** the simulator itself stays portrait, because the bridge has no orientation call yet (IOS-E5 or Core); touches are mapped back to the portrait screen. |
| Toolbar | Rotate, home, lock, volume up and down, screenshot (saves the full-size PNG), scale, always on top, Extended Controls. Shake uses a private notification and needs a live check. |
| Input | Mouse to touch (down, move, up as 0 to 1 fractions, clamped), trackpad and wheel scrolling as a one-finger drag with flick momentum, the hardware keyboard to USB HID usages (Command shortcuts stay with the Mac). **Gap:** pinch and two-finger gestures need a multi-touch call the bridge does not have. |

The geometry, scale maths, touch mapping, key map and frame pacing are pure Swift in `Core/Sources/EmulatorCore/Phone`
and tested on Linux (`PhoneWindowTests`, including golden layout snapshots). The views are in `App/IOSEmulator`.
`iOS Emulator --render-screenshots <dir>` draws them offscreen with a made-up home screen.

## Layout

| Path | What |
| --- | --- |
| `Core/` | Swift package, the emulator's one core. `EmulatorCore`: the device spec (model, iOS runtime, display and scale, a resources note), the lifecycle in DeviceLab's words, device records on disk, the `SimulatorBackend` protocol with a stub, and `DeviceManager`, which the window and headless mode both go through. Also the `ios-emulator` executable. The pure logic is Foundation only and is tested on Linux. |
| `App/` | `IOSEmulator.xcodeproj`, the SwiftUI macOS app (macOS 14 or later, Xcode 16). It links `EmulatorCore` as a local package. Windows: the phone with its side toolbar, and Extended Controls. |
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
ios-emulator --check-bundled-runner   # check the packaged UI runner layout and print its version
ios-emulator --headless --data-dir D   # serves devicelab-emu/1 on 127.0.0.1; token from DEVICELAB_EMU_TOKEN or --token-file; exits 2 without one
```

Headless mode serves DeviceLab's host contract, `devicelab-emu/1`: loopback only, a per-run token, JSON lines.
The protocol is specified in DeviceLab (`docs/api/emulator-protocol.md`). The conformance vectors DeviceLab publishes are
vendored in `Core/conformance/` (pinned SHA, `Core/scripts/fetch-conformance.sh`) and played in CI against a fake backend
(`swift test --package-path Core`). Declared capabilities: the extended controls `set_location`, `set_appearance`,
`set_battery`, `push_notification`, `set_permission`, `set_status_bar`, `biometric`, `clipboard_get`, `clipboard_set`
(see [Extended controls](#extended-controls)) and `input_touch`, `input_key`, `input_text`, `input_button`; screens:
`frames` (JPEG). Snapshots, rotation, display changes and `set_network` are not offered.

Devices are kept in `~/Library/Application Support/iOS Emulator/Devices`, one JSON file each
(`IOS_EMULATOR_HOME` overrides the base directory).

Only one headless process can use each data directory at a time. On restart it stops leftover
DeviceLab simulators before reporting ready. It preserves standalone devices, guest tokens and
simulator data. An interrupted creation or deletion appears as an error for explicit recovery.
If two records share a simulator identifier, inspect the records before restarting the emulator.

## Extended controls

Like the Android Emulator's: the **Extended Controls** window (Window menu, or the `…` button on the side toolbar,
Shift-Command-E) and `devicelab-emu/1` drive the same methods of `DeviceManager`, which call the simulator backend.
They act on a running device and need nothing but `simctl` (and, for biometrics, `notifyutil` inside the simulator).
Nothing here opens Simulator.app.

| Control | Window | `devicelab-emu/1` | How, and what it cannot do |
| --- | --- | --- | --- |
| Location | A point; a GPX route played at a speed (walk, run, cycle, drive, freeway) | `set_location` (a point), `set_location_route` (2 to 10000 points; `walk` 1.4, `run` 3, `cycle` 6, `drive` 15, `freeway` 30 m/s) | `simctl location set` / `start --speed` / `clear`. simctl takes latitude and longitude only: the protocol's optional `altitude` and `accuracy` are accepted and ignored. A GPX file's track points are used (else route points, else waypoints); more than 500 points are thinned evenly. |
| Network conditions | An explanation | not declared (`set_network` answers `unsupported`) | **Not supported.** simctl has no network shaping, and a simulator uses the Mac's network directly: shaping it means shaping the whole Mac (Network Link Conditioner, administrator rights) or running a system-wide proxy. The emulator changes neither, because both reach outside the simulator. The window lists the alternatives. |
| Appearance | Light, dark, increased contrast | `set_appearance` (light, dark, and the optional `increased_contrast` flag, declared as the `increased_contrast` capability) | `simctl ui appearance` and `ui increase_contrast`. |
| Battery | Level and state | `set_battery` | `simctl status_bar override --batteryLevel --batteryState`. **Display only:** the simulator has no battery, so apps reading `UIDevice.batteryLevel` see nothing. |
| Status bar | Time, data network, Wi-Fi and cellular bars, operator; clear | `set_status_bar` (`override`, or `clear: true`) | `simctl status_bar override` / `clear`. Overrides add up until cleared; `clear` also removes the battery override. |
| Push notifications | Bundle id and a JSON payload | `push_notification` | `simctl push` with the payload in a private temporary file (removed at once). The payload needs an `aps` object and is at most 4096 bytes. The app must be installed (checked with `simctl get_app_container`), else `failed`. |
| Privacy permissions | Service, grant, revoke or reset, per app | `set_permission` | `simctl privacy`. The services are simctl's (`all`, `calendar`, `contacts`, `contacts-limited`, `location`, `location-always`, `photos`, `photos-add`, `media-library`, `microphone`, `motion`, `reminders`, `siri`); camera and notifications are not among them. The app must be installed. |
| Biometrics | Enrol, unenrol, matching, not matching | `biometric` (`enroll`, `unenroll`, `match`, `nonmatch`) | Face ID or Touch ID by model (`BiometricKind.forModel`: the iPhone SE, iPad mini and iPad Air have Touch ID, the rest Face ID). It runs `simctl spawn <udid> notifyutil` to set and post the Darwin notifications Simulator.app uses (`com.apple.BiometricKit.enrollmentChanged`, `com.apple.BiometricKit_Sim.pearl` or `.fingerTouch` `.match` / `.nomatch`). **These are not public API:** the names live in one place (`Controls/Controls.swift`, `BiometricNotifications`) and a notification nobody listens to still succeeds, so an Xcode that renames them shows up only in the real-Mac check. |
| Clipboard | Mac to simulator and back | `clipboard_get`, `clipboard_set` | `simctl pbcopy` / `pbpaste`. UTF-8 text only, at most 1 MiB in either direction. Invalid or oversized reads fail without returning partial text. The encoded reply must also fit in one 4 MiB protocol message. `clipboard_get` answers `{"text": null}` when the pasteboard holds no text. |
| Open URL | A URL field | `open_url` | `simctl openurl`. The URL needs a scheme. |

Every request is checked against the vendored `controls.schema.json` before the device is looked at (`bad_params`);
`ControlSchemas` mirrors it by hand and a test runs both over the same requests. A control on a device that is not
`running` is `invalid_state`.

The window runs one control at a time (a click while one is running is ignored). It lists `running` devices only; over
`devicelab-emu/1` a `quarantined` device is `invalid_state` for the extended controls, as for input.

In the window the controls act on the device selected in the bar at the top (the running devices, read from the same
device records the phone window writes), and the last result or error shows at the bottom.

### Toolbar gaps closed or kept honest in IOS-E5

| Toolbar control | State |
| --- | --- |
| Shake | Done: `simctl spawn <udid> notifyutil -p com.apple.UIKit.SimulatorShake`, the notification Simulator.app posts (not public API; a rename shows up only in the real-Mac check). Over `devicelab-emu/1` it is the `shake` button in every model's `buttons` (revision 1.1): `input_button` `shake` posts the same notification once. |
| Rotate | The picture and skin turn; the simulator itself does **not**. `SimulatorIOSession.setOrientation` exists behind the backend protocol, but the bridge has no orientation call, so it fails with "Rotation is unsupported on this Xcode" and the window shows that notice. A session that gains the call is used without other changes. `set_orientation` is declared (the protocol lets it answer `unsupported`) and goes through the same `DeviceManager.setOrientation` seam, so it answers `unsupported` with that message until a bridge call exists. |
| Pinch (multi-touch) | Unsupported: the bridge sends one finger at a time. `SimulatorBackend.multiTouch` and `SimulatorIOSession.touches` are the seam and fail with "Multi-touch (pinch) is unsupported on this Xcode"; the Indigo two-finger message is not implemented because it cannot be verified without a Mac. |
| Volume | Unchanged: the experimental consumer-page HID path; where SimulatorKit lacks it the window shows "volume buttons are not supported by this Xcode". |

## The simulator backend (CoreSimulator core)

`RealSimulatorBackend` (in `EmulatorCore`) is the real `SimulatorBackend`. It is headless: it runs `xcrun simctl` and
`xcrun xcodebuild` and never opens Simulator.app.

| Part | How |
| --- | --- |
| Devices | `simctl create`, `boot`, `shutdown`, `erase`, `delete`, `rename`, `clone` in a **private device set**, `xcrun simctl --set <data dir>/DeviceSet` (`EmulatorPaths.deviceSet`). The set sits under the emulator's data directory, so the emulator's simulators never show up in Xcode's list and none of the user's is touched. `IOS_EMULATOR_HOME` moves the data directory. |
| Catalog | `simctl list -j runtimes` (iOS, available, newest first) and `devicetypes` (iPhone and iPad). |
| Apps | `simctl install` of a `.app` bundle, `launch`, `terminate`. Bundle identifiers are checked before they become arguments. |
| Frames and input | The `CoreSimulatorBridge` module (below). Without it, or on an unsupported Xcode, frames fall back to `simctl io screenshot` (a few frames a second) and input fails with a clear error. |
| Readiness | See below. |

### Readiness and the lifecycle

`start` boots the device (`simctl boot`, then `simctl bootstatus`, which waits for the boot to finish), starts the UI
runner in headless mode if its build is found, and then `DeviceManager` polls `readiness`:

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

The manifest must name `devicelab-guest/1` and a `.xctestrun` inside the directory. On each headless boot the emulator installs
the runner's `.app` bundles into the device (`simctl install`), writes a private copy of the `.xctestrun` (mode 0600,
`__TESTROOT__` resolved, a fresh port and a 192-bit token in the test target's `EnvironmentVariables`), and runs
`xcodebuild test-without-building` against the device. If no build is found the runner is optional: devices are ready at
SpringBoard. `RunnerEndpoint` (port and token) is what `guest_connect` hands to DeviceLab in IOS-E3.

### Tests

The Core tests run `RealSimulatorBackend` through the real process runner against a scripted fake `xcrun`
(`Core/Tests/EmulatorCoreTests/Fixtures/fake-xcrun`), so they run on Linux. The `app-macos` job additionally runs real
`simctl` in a temporary private set and loads the private frameworks on the runner's Xcode. The live check also exercises boot, frames and input when explicitly selected.

### Opt-in live simulator check

On a Mac with Xcode and an installed iOS runtime, run `python3 scripts/smoke-simulator.py` from the checkout.
It builds the headless CLI and boots a new private simulator through the same manager as the desktop
window. It installs a tiny test app compiled
locally for the simulator and requires its red screen to turn green after a real input event. It stops and
deletes the simulator and checks two authenticated connections using DeviceLab's handshake before cleanup.
On an unsupported host or with no available iOS
runtime, the script prints SKIP and exits 77. A failed operation or timeout is a failure.

To also test the automation runner, append `--runner /path/to/unpacked-runner` using a trusted runner build.
That check uses the actual CLI to create a second private simulator, request a screen, check rejection of
missing and invalid credentials, authenticate the guest, check health, stop, delete and reconnect. It can expose Xcode
destination discovery problems. It does not move any simulator into the default set. The normal smoke check
does not exercise the XCUITest runner, the packaged app window or the DeviceLab service.

## Releases

A release is a tag `v<version>` (for example `v0.1.0`). The version must equal `EmulatorVersion.current` and the Xcode
project's `MARKETING_VERSION` (`scripts/check-version.sh` checks both, and the tag). The **Release** workflow
(`release.yml`) builds everything through `package.yml`; a tag publishes the GitHub release, and a manual dispatch only
builds, verifies and keeps the files as the `release-files` artifact. Every pull request builds the same files
(the `package` job in `check.yml`).

| Asset | What |
| --- | --- |
| `iOS-Emulator-<version>.dmg` | The app: `iOS Emulator.app` and an Applications link. Universal (arm64 and x86_64), macOS 14 or later. |
| `iOS-Emulator-<version>.dmg.sha256` | The dmg's checksum line. |
| `devicelab-ios-runner-<runner version>-iphonesimulator.zip` | The UI runner archive (`runner/VERSION`; the same archive the **Runner release** workflow builds). |
| `devicelab-ios-runner-<runner version>-iphonesimulator.zip.sha256` | Its checksum line. |
| `SHA256SUMS` | One line per file above that is not a checksum file (the dmg and the runner zip). |

Checksum files are plain `shasum -a 256` output: `<64 hex digits><two spaces><file name>`, one line per file, file
names without a directory. Check them with `shasum -a 256 -c SHA256SUMS` (or `sha256sum -c`). DeviceLab's
`components.json` pins a download as its url plus sha256:

- url: `https://github.com/MHughesDev/ios/releases/download/v<version>/iOS-Emulator-<version>.dmg`
- sha256: the hex digits in `iOS-Emulator-<version>.dmg.sha256`

**Install paths** (DeviceLab's `emulator-protocol.md`, "Finding the command"). Dragging the app to `/Applications` (or
`~/Applications`) puts the headless command at `/Applications/iOS Emulator.app/Contents/MacOS/ios-emulator`, which is
where DeviceLab looks. The app also carries the runner build in `Contents/Resources/Runner`, where the emulator finds it
(also from the headless command, which has no main bundle of its own).

**Signing.** Optional, and only when the repository secrets exist; without them the dmg is ad-hoc signed and the build
passes (Gatekeeper asks for right-click > Open the first time). `MACOS_CERTIFICATE` (base64 `.p12` of a Developer ID
Application certificate), `MACOS_CERTIFICATE_PASSWORD` and `MACOS_SIGN_IDENTITY` sign the app, the headless binary and
the dmg with the hardened runtime. Add `APPLE_ID`, `APPLE_TEAM_ID` and `APPLE_APP_PASSWORD` (an app-specific password)
to notarise and staple the dmg.

**Build the dmg locally** on a Mac: `runner/scripts/build-release.sh`, then `scripts/package-dmg.sh --runner
runner/dist/devicelab-ios-runner-<version>-iphonesimulator.zip`, `scripts/verify-dmg.sh dist/iOS-Emulator-<version>.dmg`
and `scripts/make-checksums.sh`.

**Update check.** App menu > Check for Updates… asks GitHub for the releases list (`UpdateChecker` in Core, tested with a
fake HTTP source), ignores `runner-v*`, draft and pre-release tags, and says whether a newer `v<version>` exists. The
notice can open the release page. The app never downloads or installs an update, and checks only when you ask.

## The UI runner

[`runner/`](runner/README.md) is installed into each simulator and gives DeviceLab the accessibility tree with
screen bounds, tap, type, swipe, app launch and terminate, and system alerts, over `devicelab-guest/1`
([guest-protocol.md](https://github.com/MHughesDev/device_lab/blob/master/docs/api/guest-protocol.md)). It is
released as a pinned simulator build by the **Runner release** workflow on a `runner-v<version>` tag. Its protocol
core is tested with `swift test --package-path runner/GuestProtocol`.

Apache-2.0. No affiliation with Apple.
