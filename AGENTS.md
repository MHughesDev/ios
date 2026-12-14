# iOS Emulator: agent notes

This repository is the iOS Emulator (DeviceLab
[ADR-0030](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0030-apple-emulators-as-standalone-products.md)).
The work is the PR plan in DeviceLab's
[apple-emulators-plan.md](https://github.com/MHughesDev/device_lab/blob/master/docs/roadmap/apple-emulators-plan.md),
items IOS-E1 to IOS-E7. Read the [README](README.md) first.

- **One core.** Simulator logic lives in `Core/` (`EmulatorCore`). The app window (`App/`) and headless mode
  (`ios-emulator`) are both clients of `DeviceManager`; never write simulator logic in either of them.
- **Contracts live in DeviceLab.** `devicelab-emu/1` (DL-E1, `docs/api/emulator-protocol.md`) and
  `devicelab-guest/1` (`docs/api/guest-protocol.md`). Change the spec there first; this repo pins its conformance
  vectors.
- **Lifecycle words are DeviceLab's** (`apps/api/app/lab/fsm.py`): creating, stopped, starting, running, stopping,
  resetting, quarantined, error, deleting. `DeviceLifecycleTests` guards them.
- **Headless, always.** Simulators live in the emulator's private device set and never open Simulator.app.
- **Linux-testable core.** Keep `EmulatorCore`'s pure logic Foundation only; guard Apple-only code with
  `#if os(macOS)` or `#if canImport(...)`. CI tests Core on `swift:6.0-noble` and builds the app on `macos-15` with
  Xcode 16.4.
- **`runner/`** is the in-simulator UI runner with its own README, release workflow and conformance copy. Change it
  only for runner work.
- No Apple assets, OS images, runtimes, credentials or personal data in the repository. Do not install runtimes or
  change host settings on someone's behalf.
- Work on a branch, open a PR, merge on green CI. Never push to main or force-push.

Checks: `swift test --package-path Core`, `swift test --package-path runner/GuestProtocol`,
`python -m unittest discover -s runner/tests`, and on a Mac the `xcodebuild` command in the README.
