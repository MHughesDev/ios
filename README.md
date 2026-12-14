# Orbit Mobile

A local mobile workspace for everyday notes, tasks and timing, in the browser.

![Mobile workspace](preview.png)

## Engineering handoff

**[Start your session here](START_HERE.md)** for open issues, merge order and the original six workstreams.

Start with [agent instructions](AGENTS.md) and the [six workstreams](TASKS.md). The [roadmap](ROADMAP.md) links the milestones and acceptance criteria.

[Verification record](EVIDENCE.md) · [Product vision](VISION.md) · [Architecture](ARCHITECTURE.md) · [Decisions](DECISIONS.md) · [Design](DESIGN.md) · [Integration](INTEGRATION.md) · [Compatibility](COMPATIBILITY.md) · [Testing](TESTING.md)

## Start here

Use Git and Python 3.10 or newer. The shared shell and build tool come from a pinned [Orbit Desktop](https://github.com/MHughesDev/mac) submodule. GitHub source ZIPs omit submodules. For browser use you can also download the orbit-mobile artifact from a successful Actions run. Extract the artifact, open a terminal in the folder containing index.html and run `python -m http.server 8081 --bind 127.0.0.1`. Use the same address and port each time to reach your saved workspaces.

```sh
git clone --recurse-submodules https://github.com/MHughesDev/ios.git
cd ios
python mac/orbit/build.py
python -m http.server 8081 --directory dist --bind 127.0.0.1
```

Open http://127.0.0.1:8081. Choose **+** for a workspace inspired by iOS 17, 18 or 26. **Versions** checks only the minimum OS number. Local data is unencrypted browser storage. Use one tab and save important notes separately.

## Real iOS Simulator devices

This repository no longer launches or controls Apple's Simulator. [DeviceLab](https://github.com/MHughesDev/device_lab) owns iOS Simulator devices, their lifecycle, host readiness and agent control ([ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md)). The browser workspace runs independently and is not an iOS device: it cannot run iOS software.

## iOS UI runner (for DeviceLab)

[`runner/`](runner/README.md) holds the iOS UI runner. Under ADR-0029 it is the only part of this repository that
runs inside a DeviceLab iOS simulator. It is one long-running XCUITest that serves DeviceLab's guest protocol
(`devicelab-guest/1`, specified in DeviceLab's
[`docs/api/guest-protocol.md`](https://github.com/MHughesDev/device_lab/blob/master/docs/api/guest-protocol.md)) at
`http://127.0.0.1:$DEVICELAB_RUNNER_PORT/rpc`. Every request carries `Authorization: Bearer $DEVICELAB_RUNNER_TOKEN`.
It provides the accessibility tree with screen bounds, tap, type, swipe, app launch and terminate, and system
alerts. DeviceLab starts it with `xcodebuild test-without-building` and passes `DEVICELAB_RUNNER_TOKEN` and
`DEVICELAB_RUNNER_PORT` as `TEST_RUNNER_`-prefixed variables. It is released as a pinned simulator build:
`devicelab-ios-runner-<version>-iphonesimulator.zip`, built and attached to a GitHub release by the **Runner release**
workflow on a `runner-v<version>` tag ([cutting a release](runner/README.md#cutting-a-release)). It is a skeleton that has never been built on a Mac. The
protocol core is tested with `cd runner/GuestProtocol && swift test`. The Orbit web workspace above is separate and
unchanged.

## Maintaining the dependency

After pulling changes run `git submodule update --init`. To adopt an upstream change, review the Mac main commit and update the submodule pointer in a dedicated PR. Keep old profile IDs. Run `node --test test.js`, `python -m unittest`, the build command above and `python smoke.py` with Playwright and Chromium installed. The browser artifact contains only dist. To publish after merge, enable GitHub Actions as the Pages source and dispatch **Verify and package** on main.

Apache-2.0. No affiliation with Apple.
