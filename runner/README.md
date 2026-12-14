# DeviceLab iOS UI runner

The code that runs **inside** a DeviceLab iOS simulator and gives DeviceLab what the screen alone cannot: the
accessibility tree with real screen bounds, taps and swipes on elements, typing, app launch and terminate, and
system alerts. It is the WebDriverAgent pattern, written fresh: one long-running XCUITest that serves requests on
loopback.

Ownership is set by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md)
(plan item IOS-4): this repository owns only this in-guest runner. DeviceLab owns the simulator, its lifecycle, the
screen, agent access and everything else on the host, and starts and stops the runner (plan item DL-13). The
contract between them is DeviceLab's guest protocol, `devicelab-guest/1`, specified in DeviceLab at
[`docs/api/guest-protocol.md`](https://github.com/MHughesDev/device_lab/blob/master/docs/api/guest-protocol.md).
That document wins over this README. A change to the protocol is made there first.

Status: **skeleton, never built on a Mac.** The protocol core (`GuestProtocol/`) is unit-tested on Linux. The
XCUITest code has only been type-checked on Linux against hand-written stand-ins for the XCTest, Network and UIKit
declarations it uses, which proves nothing about the real SDK. The Xcode project parses, but it has never been
opened in Xcode. See [Unverified](#unverified).

## Layout

| Path | What |
| --- | --- |
| `GuestProtocol/` | Swift package, Foundation only (no XCTest, no UIKit): JSON framing, `hello` with the token check, the capability registry, dispatch, parameter checks, the HTTP/1.1 parser and router, and the conversion of an element snapshot into DeviceLab's unified UI tree. Tested with a fake driver and a fake host (`swift test`). |
| `RunnerUITests/` | The UI-testing bundle: `DeviceLabRunnerTests.testServe` (the long-running test), `LoopbackServer` (Network.framework `NWListener` on 127.0.0.1), and `XCUIDriver` (the `RunnerDriver` over `XCUIApplication`). |
| `RunnerHost/` | A blank SwiftUI app. Xcode needs a target application for a UI-testing bundle. DeviceLab never drives it. |
| `DeviceLabRunner.xcodeproj` | Hand-written project, one shared scheme `DeviceLabRunner`. Links `GuestProtocol` as a local package. Xcode 15 or later. |
| `scripts/build-release.sh` | Builds the release archive DeviceLab pins. |
| `scripts/run-local.sh` | Manual smoke test on a Mac against a booted simulator. |
| `VERSION` | The runner version (`MAJOR.MINOR.PATCH`). It is reported in `hello` and names the archive. |

## How DeviceLab runs it

DeviceLab picks a free loopback port and a random token for each device, then runs:

```sh
TEST_RUNNER_DEVICELAB_RUNNER_TOKEN=<token> \
TEST_RUNNER_DEVICELAB_RUNNER_PORT=<port> \
xcodebuild test-without-building \
  -xctestrun <unpacked archive>/DeviceLabRunner.xctestrun \
  -destination id=<simulator udid> \
  -only-testing:RunnerUITests/DeviceLabRunnerTests/testServe
```

`xcodebuild` strips the `TEST_RUNNER_` prefix and puts the variables in the test runner's environment. DeviceLab can
also write them into a private copy of the `.xctestrun`, under the test target's `EnvironmentVariables`. That keeps
the token out of `xcodebuild`'s own environment. Write the copy with mode 0600.

The Simulator shares the Mac's network stack, so the runner's listener on 127.0.0.1 is the host's loopback.
DeviceLab connects to `http://127.0.0.1:<port>/rpc` and calls `hello` until it answers. The test also prints
`DEVICELAB_RUNNER_READY port=<port> version=<version>` to the test log once it is listening. The test runs until
DeviceLab ends it by terminating `xcodebuild`, or shutting down the simulator. If the listener fails, the test fails
with a `DEVICELAB_RUNNER:` message.

### Environment

| Variable | Required | Meaning |
| --- | --- | --- |
| `DEVICELAB_RUNNER_TOKEN` | yes | The secret `hello` must present. At least 16 characters. Compared in constant time. |
| `DEVICELAB_RUNNER_PORT` | yes | The TCP port to listen on, from 1024 to 65535, bound to 127.0.0.1 only (`acceptLocalOnly`). |
| `DEVICELAB_RUNNER_TIMEOUT_MS` | no | How long one request may run before it gets a `timeout` error. Default 30000. |

If a required variable is missing or wrong, the test fails at once and says which one.

### Device sets: a known risk for DL-13

DeviceLab puts every simulator in its own device set (`simctl --set <data_dir>/set`), so its devices never mix with
the user's. As far as is known, `xcodebuild` cannot do this:

- `-destination id=<udid>` resolves devices through CoreSimulator's **default** device set
  (`~/Library/Developer/CoreSimulator/Devices`). No documented `xcodebuild` option or environment variable points it
  at another set.
- `SIMCTL_CHILD_*` only passes environment variables into processes that `simctl` launches. `xcodebuild` uses no
  `simctl` to find its destination, so these do not help.
- `DEVELOPER_DIR` chooses the Xcode, not the device set.
- Launching the runner app directly (`simctl --set … launch`) does not work either. XCUITest needs the test session
  that `xcodebuild` sets up with `testmanagerd`.

This has not been tested on a Mac. DL-13 should check it on the pinned Xcode first: boot a device in a private set,
then run the command above. If `xcodebuild` cannot find the destination, these are the options, and none is decided
here:

1. Run the test session without `xcodebuild`, the way `idb` does it (`idb_companion --device-set-path`, built on
   the private XCTestBootstrap framework). That would be a new dependency, or new code, for DeviceLab, and needs an
   ADR.
2. Create the runner-enabled simulators in the default set, which gives up the isolation. Not recommended.

The archive works either way. It holds the standard `.xctestrun` layout, with `RunnerUITests-Runner.app` (which has
`PlugIns/RunnerUITests.xctest` inside) and `RunnerHost.app`, which is what any XCTest driver needs.

## Protocol (`devicelab-guest/1` over loopback HTTP)

Each request is one `POST /rpc` with a JSON body `{"id": int, "method": str, "params": {}}`. The answer is HTTP 200
with `{"id", "result"}` or `{"id", "error": {"code", "message"}}`. The error codes are `unauthorized`,
`unknown_method`, `bad_params`, `unsupported`, `failed` and `timeout`. Any status other than 200 means the HTTP
request itself was wrong: 404 for another path, 405 for another method, 411, 413 or 501 for the body framing, and
403 for a request with an `Origin` header (a web page). The connection supports HTTP/1.1 keep-alive and pipelining.
Bodies need a `Content-Length` header. Chunked bodies are not supported. Each body is at most 1 MiB.

**Authentication is per TCP connection.** `hello` must succeed on a connection before that connection can call any
other method, `health` included. DeviceLab should keep one persistent connection per runner. If the connection
drops, it calls `hello` again.

`hello` takes `{"protocol": "devicelab-guest/1", "token": str}` and returns
`{"protocol", "guest": {"name": "devicelab-ios-runner", "version"}, "os": {"family": "ios", "version"},
"capabilities": [...]}`. A different protocol string gets `unsupported`. Capabilities gate methods, never OS
versions. The runner advertises exactly the methods it has registered.

| Method | Capability | Params | Result |
| --- | --- | --- | --- |
| `health` | (core) | none | `{"ok": true, "uptime_ms", "app"}`, where `app` is the foreground app's bundle id |
| `ui_tree` | `ui_tree` | `bundle_id`? (default: the foreground app), `max_nodes`? (1–10000, default 2500) | DeviceLab's unified UI tree, see below |
| `tap` | `tap` | `{x, y}` in screen pixels, **or** `{element}` (a node id from the last `ui_tree`), plus `duration_ms`? (0–10000, a long press) | `{x, y}`, the point tapped |
| `type_text` | `type_text` | `text` (1–10000 characters) | `{}`. Types into the element that has keyboard focus |
| `swipe` | `swipe` | `x, y, x2, y2` in screen pixels, `duration_ms`? (50–10000, default 300) | `{}` |
| `launch_app` | `launch_app` | `bundle_id`, `arguments`? `[str]`, `environment`? `{str: str}` | `{bundle_id}`. Relaunches the app if it is running |
| `terminate_app` | `terminate_app` | `bundle_id` | `{bundle_id, was_running}` |
| `alerts` | `alerts` | `action`: `list` (default), `accept` or `dismiss`, plus `button`? (a label, with accept or dismiss) | `list`: `{"alerts": [{title, message, buttons, source: "system" or "app"}]}`. Otherwise `{button}`, the button pressed. `accept` presses the last button and `dismiss` the first, unless `button` names one. |

**The UI tree** has the shape of DeviceLab's `EngineDevice.ui_tree`:
`{"nodes": [{id, role, name, value, bounds: [x, y, w, h], focused, enabled, secure, children: [ids]}], "root",
"screen": {w, h}}`. It also has `scale` (pixels per point), `app` (the bundle id read), and `title` (the first
navigation bar's title) and `truncated` (`"nodes"`) when present. A node can also carry `identifier` (the
accessibility identifier), `checked` (switches and checkboxes), `selected` and `filled`. The root is the whole
screen (`role: "screen"`). Its children are the app's element tree, followed by any SpringBoard alerts on top of
it. Bounds and the screen size are in **screen pixels** (points times the screen scale). These are the coordinates
that `tap` and `swipe` take. Elements wholly off the screen are left out. A secure text field is `secure: true`,
has no value, and has no children. It says only whether it is `filled`. Roles use the same words as DeviceLab's other engines:
`button`, `text`, `textbox`, `passwordtext`, `switch`, `cell`, `list`, and so on. Unknown element types are
`group`.

Requests run one at a time on the main thread, because XCUIElement calls must run there. A request that runs past
the time limit gets `timeout`. The work still finishes, and later requests wait behind it. An XCTest failure inside
a request, such as no keyboard focus for `type_text` or an app that is not installed, becomes that request's
`failed` error. It does not end the test.

## Release archive

`runner/scripts/build-release.sh [version]` (macOS, Xcode 15 or later) runs `xcodebuild build-for-testing` for
`generic/platform=iOS Simulator` (arm64 and x86_64, Release, ad hoc signed) and writes:

```
runner/dist/devicelab-ios-runner-<version>-iphonesimulator.zip
runner/dist/devicelab-ios-runner-<version>-iphonesimulator.zip.sha256
```

The zip has one top-level folder with the same name, containing:

```
DeviceLabRunner.xctestrun          # stable name; paths inside are relative to it (__TESTROOT__)
Release-iphonesimulator/
  RunnerUITests-Runner.app         # the test runner (PlugIns/RunnerUITests.xctest inside)
  RunnerHost.app
manifest.json                      # name, version, protocol, platform, min_ios, xctestrun, test, xcode, sdk, commit
```

Versions follow semver, with the protocol in mind. A patch release fixes the runner. A minor release adds
capabilities, which DeviceLab discovers through `hello`. A new protocol version is a major release. Releases are
tagged `runner-v<version>`, and the zip and its `.sha256` are attached to the GitHub release. DeviceLab pins the url
and sha256 in the `ios_sim` engine's `components.json` and installs the archive with its `python:` installer hook
(ADR-0029, decision 5). A runner release reaches users only when DeviceLab bumps that pin.

## Development

The protocol core runs on any platform with Swift 5.9 or later:

```sh
cd runner/GuestProtocol && swift test
# without a local toolchain:
docker run --rm -v "$PWD":/pkg -w /pkg swift:6.0-noble swift test --scratch-path /tmp/build
```

On a Mac, open `runner/DeviceLabRunner.xcodeproj`, or build and smoke-test from the command line:

```sh
runner/scripts/build-release.sh
xcrun simctl boot <udid>            # a simulator in the default device set
runner/scripts/run-local.sh <udid>  # starts the runner, then calls hello, health and ui_tree
```

The runner needs no signing team. Simulator builds are ad hoc signed (`CODE_SIGN_IDENTITY=-`).

## Unverified

None of the following has run. It needs a Mac with Xcode:

- The Xcode project opens and builds, the local package links, and `build-for-testing` produces the archive layout
  described above.
- `NWListener` with `requiredLocalEndpoint` 127.0.0.1 binds the host loopback from inside the simulator.
- Main-queue dispatch while the test spins the run loop serves XCUIElement calls without deadlocking. This is the
  pattern WebDriverAgent uses.
- `record(_:)` keeps an XCUIElement failure from ending the test while `continueAfterFailure` is true.
- `XCUIElementSnapshot.hasFocus` on iOS, the screen geometry from `UIScreen.main` in the runner process, and
  whether coordinates stay correct in landscape.
- Finding the foreground app. XCUITest has no public API for it, so the runner checks the apps it launched or was
  asked about, and otherwise uses SpringBoard.
- Running against a device in a private device set (see [Device sets](#device-sets-a-known-risk-for-dl-13)).
