# DeviceLab iOS UI runner

The code that runs **inside** a DeviceLab iOS simulator and gives DeviceLab what the screen alone cannot: the
accessibility tree with real screen bounds, taps and swipes on elements, typing, app launch and terminate, and
system alerts. It is the WebDriverAgent pattern, written fresh: one long-running XCUITest that serves requests on
loopback.

Ownership is set by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md)
(plan item IOS-4): this repository owns only this in-guest runner. DeviceLab owns the simulator, its lifecycle, the
screen, agent access and everything else on the host, and starts and stops the runner (plan item DL-13). The
contract between them is DeviceLab's guest protocol, `devicelab-guest/1`, specified in DeviceLab at
[`docs/api/guest-protocol.md`](https://github.com/MHughesDev/device_lab/blob/master/docs/api/guest-protocol.md)
(plan item DL-2, merged on `master`). That document
wins over this README. A change to the protocol is made there first.

Status: **skeleton, never built on a Mac.** The protocol core (`GuestProtocol/`) is unit-tested on Linux. The
XCUITest code has only been type-checked on Linux against hand-written stand-ins for the XCTest, Network and UIKit
declarations it uses, which proves nothing about the real SDK. The Xcode project parses, but it has never been
opened in Xcode. See [Unverified](#unverified).

## Layout

| Path | What |
| --- | --- |
| `GuestProtocol/` | Swift package, Foundation only (no XCTest, no UIKit): JSON framing, `hello`, the capability registry, dispatch, parameter checks, the HTTP/1.1 parser, router and per-connection handling (`RPCHTTPConnection`, which `LoopbackServer` feeds), and the conversion of an element snapshot into DeviceLab's unified UI tree. Tested with a fake driver and a fake host, and against DeviceLab's conformance vectors (`swift test`). |
| `RunnerUITests/` | The UI-testing bundle: `DeviceLabRunnerTests.testServe` (the long-running test), `LoopbackServer` (Network.framework `NWListener` on 127.0.0.1), and `XCUIDriver` (the `RunnerDriver` over `XCUIApplication`). |
| `RunnerHost/` | A blank SwiftUI app. Xcode needs a target application for a UI-testing bundle. DeviceLab never drives it. |
| `DeviceLabRunner.xcodeproj` | Hand-written project, one shared scheme `DeviceLabRunner`. Links `GuestProtocol` as a local package. Xcode 15 or later. |
| `scripts/build-release.sh` | Builds the release archive DeviceLab pins. |
| `scripts/verify-release.py` | Checks an archive: its `.sha256`, its layout, its manifest and its `.xctestrun`. Tested in `tests/` on any OS. |
| `scripts/run-local.sh` | Manual smoke test on a Mac against a booted simulator. |
| `scripts/fetch-conformance.sh` | Fetches DeviceLab's conformance vectors at the pinned commit into `conformance/v1/` (`--verify`: check the committed copy offline). |
| `conformance/` | The pinned copy of DeviceLab's devicelab-guest/1 conformance vectors: `DEVICELAB_SHA` (the DeviceLab commit), `v1/` (the files), `SHA256SUMS`. |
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
DeviceLab sends requests to `http://127.0.0.1:<port>/rpc`, each with `Authorization: Bearer <token>`. It calls
`hello` until it answers. The test also prints
`DEVICELAB_RUNNER_READY port=<port> version=<version>` to the test log once it is listening. The test runs until
DeviceLab ends it by terminating `xcodebuild`, or shutting down the simulator. If the listener fails, the test fails
with a `DEVICELAB_RUNNER:` message.

### Environment

| Variable | Required | Meaning |
| --- | --- | --- |
| `DEVICELAB_RUNNER_TOKEN` | yes | The per-device token, which DeviceLab issues with at least 128 bits, URL-safe. It is `hello`'s `token` and every request's `Authorization: Bearer` value. At least 22 characters. Compared in constant time and never logged. |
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

What the runner implements of guest-protocol.md, plus the choices that document leaves to the guest.

**Transport.** Each request is one `POST /rpc` with `Content-Type: application/json`, the request
`{"id": int, "method": str, "params": {}}` as its body, and **`Authorization: Bearer <token>` on every request**.
The header is checked first and is the only authentication: a missing or wrong one (another scheme included) gets
HTTP 401 whatever the body holds, and the runner never decodes that body, so the 401 body is always
`{"id": null, "error": {"code": "unauthorized", "message": "…"}}` and never repeats the token. Only an authenticated
request gets the envelope checks, in guest-protocol.md's order: a body that is not a JSON object with an integer `id`
gets `bad_params` with `"id": null`, a missing or non-string `method` gets `unknown_method`, a `params` that is not an
object gets `bad_params`. Every other protocol response is HTTP 200,
errors included: `{"id", "result"}` or `{"id", "error": {"code", "message"}}`. The error codes are `unauthorized`,
`unknown_method`, `bad_params`, `unsupported`, `failed` and `timeout`. A method devicelab-guest/1 defines that the
runner does not list (`exec`, `push_file`, ...) gets `unsupported`; any other name gets `unknown_method`. Messages are
at most 4 MiB. The other statuses are the runner's own: 404 for another path, 405
for another method, 411, 413 or 501 for body framing (send `Content-Length`; chunked bodies are not supported), and
403 for a request with an `Origin` header (a web page). Connections support HTTP/1.1 keep-alive and pipelining.
Parameters a method does not know are ignored.

**`hello`** takes `{"protocol": "devicelab-guest/1", "token": str}` and returns
`{"protocol", "guest": {"name": "devicelab-ios-runner", "version"}, "os": {"family": "ios", "version"},
"capabilities": [...]}`. `version` is the runner release and `os.version` is the simulator's iOS version. A
different protocol string gets `unsupported`. Over HTTP, `hello` is optional and the host's first call, but
authentication comes from the bearer header alone: `hello`'s `token` parameter is ignored (wrong or missing, the
call succeeds). Each `hello` answers with the current set of capabilities. Each capability name is a
method name. The runner lists `hello` and `health`, which are always served, plus the methods its driver
implements, and nothing else.

| Method | Params | Result |
| --- | --- | --- |
| `health` | none | `{"ok": true}`, plus `uptime_ms` and `app` (the foreground app's bundle id) |
| `ui_tree` | `max_nodes`? (1–10000, default 2500), `bundle_id`? (read that app instead of the foreground app; SpringBoard alerts are still added) | the unified UI tree, see below |
| `tap` | `x`, `y` in screen pixels, `duration_ms`? (0–10000, a long press) | `{}` |
| `type_text` | `text` (1–10000 characters) | `{}`. Types into the focused element, or gives `failed` when nothing has keyboard focus |
| `swipe` | `x1`, `y1`, `x2`, `y2` in screen pixels, `duration_ms`? (50–10000, default 300) | `{}` |
| `launch_app` | `bundle_id`, `args`? `[str]` | `{}`. Without `args`, `activate()` brings the installed app to the front. With `args`, it is relaunched with them. No `pid`, because XCUITest has no public API for it |
| `terminate_app` | `bundle_id` | `{"terminated": bool}`. False when the app was not running |
| `alerts` | `action`: `list`, `accept` or `dismiss`, plus `button`? (a label) | `list`: `{"alerts": [{title, message, buttons, source}]}`, frontmost first, where `source` is `system` or `app`. Otherwise `{"handled": bool}`, which is false when no alert is shown. An unknown `button` gives `failed`. The default button is taken to be the last button and the cancel button the first: XCUITest does not say which is which |

**The UI tree** has the shape of guest-protocol.md's `ui_tree`, which is DeviceLab's `EngineDevice.ui_tree`:
`{"nodes": [{id, role, name, value, bounds: [x, y, w, h], focused, enabled, secure, children: [ids]}], "root",
"screen": {w, h}, "app"}`.

- **Optional fields.** `title` is the first navigation bar's title. `truncated` is `"nodes"` when the cap stopped
  the walk. `scale` is pixels per point; it is not in the protocol, and the host ignores it. A node can also carry
  `identifier` (the accessibility identifier), `checked` (switches, toggles and checkboxes), `selected` and
  `filled`.
- **Structure.** The root is the whole screen (`role: "screen"`). Its children are the foreground app's element
  tree, followed by any SpringBoard alerts on top of it.
- **Coordinates.** Bounds and the screen size are in **screen pixels**: XCUITest's points times the screen scale.
  These are the coordinates that `tap` and `swipe` take. Elements wholly off the screen are left out.
- **Secure fields.** A `secureTextField` is `secure: true`, has `value: null` and no children, and says only whether
  it is `filled`.
- **Roles.** Element types map to the unified words (`button`, `statictext`, `textbox`, `passwordtext`, `switch`,
  `cell`, `list`, and so on, in `GuestProtocol/Sources/GuestProtocol/UITree.swift`). `other` becomes `group`. A type
  with no unified word keeps its own name in lower case.

**The foreground app.** XCUITest has no public API that names the foreground app. The runner checks the apps it
was asked to launch or terminate, most recent first, and takes the one that is `runningForeground`. If none is, it
uses SpringBoard. An app the user opened from the home screen therefore shows as SpringBoard until DeviceLab calls
`launch_app` for it, or names it with `ui_tree`'s `bundle_id` parameter. That parameter is an additive change
within devicelab-guest/1, approved for DL-13.

**Threading.** Requests run one at a time on the main thread, because XCUIElement calls must run there. The
protocol allows concurrency, but this runner does not use it. A request that runs past
`DEVICELAB_RUNNER_TIMEOUT_MS` gets `timeout`. The work still finishes, and later requests wait behind it. An
XCTest failure inside a request becomes that request's `failed` error and does not end the test. Examples are no
keyboard focus for `type_text`, or an app that is not installed. Error messages never contain the token.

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
manifest.json                      # see below
```

`manifest.json` describes the build:

| Field | Value |
| --- | --- |
| `name` | `devicelab-ios-runner` |
| `version` | the runner version, also reported in `hello` |
| `protocol` | `devicelab-guest/1`, read from `guestProtocolVersion` in `GuestProtocol/Sources/GuestProtocol/RPC.swift` |
| `platform` | `iphonesimulator` |
| `min_ios` | the lowest iOS simulator runtime it runs on, read from the project's `IPHONEOS_DEPLOYMENT_TARGET` (15.0) |
| `xctestrun`, `test` | `DeviceLabRunner.xctestrun` and `RunnerUITests/DeviceLabRunnerTests/testServe`, for `xcodebuild` |
| `xcode`, `xcode_build` | the Xcode that built it, for example `16.4` and `16F6` |
| `sdk` | the iOS Simulator SDK version it was built against |
| `commit` | the commit it was built from |

Versions follow semver, with the protocol in mind. A patch release fixes the runner. A minor release adds
capabilities, which DeviceLab discovers through `hello`. A new protocol version is a major release. Releases are
tagged `runner-v<version>`, and the zip and its `.sha256` are attached to the GitHub release. DeviceLab pins the url
and sha256 in the `ios_sim` engine's `components.json` and installs the archive with its `python:` installer hook
(ADR-0029, decision 5). A runner release reaches users only when DeviceLab bumps that pin.

`scripts/verify-release.py <zip> [--version X.Y.Z]` checks an archive and the `.sha256` beside it: one top-level
folder named after the zip, the files above, the manifest fields, and a `.xctestrun` that finds the products
through `__TESTROOT__` rather than absolute build paths.

### Cutting a release

The **Runner release** workflow (`.github/workflows/runner-release.yml`) builds and publishes a release on a
`macos-15` runner with Xcode 16.4 (`XCODE_VERSION` in the workflow).

1. In a pull request, set `VERSION` to the new version and describe the change. Merge it to `main`.
2. Tag the merge commit and push the tag: `git tag runner-v<version> <commit> && git push origin runner-v<version>`.
   Or run the workflow from the Actions tab (**Run workflow**) on `main` with the version; it then creates the tag
   on that commit when it publishes.
3. The workflow refuses a version that is not `MAJOR.MINOR.PATCH` or differs from `VERSION`. It then runs
   `swift test` on `GuestProtocol` and the verifier's tests, runs `scripts/build-release.sh <version>`, checks the
   archive with `scripts/verify-release.py` and `shasum -a 256 -c`, and smoke-tests it (below).
4. It creates the GitHub release `runner-v<version>` with the zip and its `.sha256` attached. The release notes and
   the run's summary show the asset url and the sha256. Re-running the workflow for a version that already has a
   release replaces its two assets (`gh release upload --clobber`), which changes the sha256: do that only before
   DeviceLab pins it.

The smoke test boots an iPhone simulator from the runner image's default device set, unpacks the archive, starts it
the way DeviceLab does (`xcodebuild test-without-building` with the `TEST_RUNNER_` variables), and checks that
`hello` answers with `devicelab-guest/1` and the release version, that `health` is ok, and that a request without
the token gets HTTP 401. It is `continue-on-error: true` until it has passed on a hosted runner: a failure leaves a
warning, is named in the release notes, and keeps the `xcodebuild` log as the `runner-smoke-log` artifact, but does
not block the release. Read it before DeviceLab pins that archive.

### How DeviceLab pins a release

Each release has two assets, at fixed urls:

```
https://github.com/MHughesDev/ios/releases/download/runner-v<version>/devicelab-ios-runner-<version>-iphonesimulator.zip
https://github.com/MHughesDev/ios/releases/download/runner-v<version>/devicelab-ios-runner-<version>-iphonesimulator.zip.sha256
```

The `.sha256` file is one line, `<sha256>  <file name>`, the output of `shasum -a 256`. DeviceLab's change that bumps
the pin puts the zip's url and that sha256 in the runner entry of `apps/api/app/engines/ios_sim/components.json`
(for the `macos-*` platforms), next to its `python:` installer hook, and sets the entry's `version`. DeviceLab's
component installer checks the sha256 of what it downloads. The runner entry and its hook belong to DeviceLab (plan
item DL-13); this repository only publishes the archive. Before bumping, check that the manifest's `protocol` is the
one DeviceLab speaks and that its `min_ios` and `xcode` suit DeviceLab's pinned Xcode.

## Development

The protocol core runs on any platform with Swift 5.9 or later:

```sh
swift test --package-path runner/GuestProtocol
# without a local toolchain (mount the repository: the tests read runner/conformance/):
docker run --rm -v "$PWD":/src -w /src swift:6.0-noble swift test --package-path runner/GuestProtocol --scratch-path /tmp/build
```

`ConformanceTests` plays DeviceLab's shared conformance vectors (DeviceLab's `docs/api/guest-protocol-conformance/`)
against the runner in-process: every `http` and `both` vector, gated on the capabilities `hello` lists, sent as raw
HTTP bytes through `RPCHTTPConnection` (the code `LoopbackServer` runs) with a fake driver, so vectors that need a
real UI check the shape built from the fake's snapshot. The vectors are a committed copy of DeviceLab commit
`conformance/DEVICELAB_SHA`. To move to newer vectors, put the new full sha in that file and run
`runner/scripts/fetch-conformance.sh`, which needs `GH_TOKEN` (DeviceLab's repository is private, so the
raw.githubusercontent.com URLs its spec names answer 404 without credentials); it checks every file against the
pinned tree's blob ids and rewrites `SHA256SUMS`. CI runs `fetch-conformance.sh --verify` before `swift test`.

On a Mac, open `runner/DeviceLabRunner.xcodeproj`, or build and smoke-test from the command line:

```sh
runner/scripts/build-release.sh
xcrun simctl boot <udid>            # a simulator in the default device set
runner/scripts/run-local.sh <udid>  # starts the runner, then calls hello, health and ui_tree
```

The runner needs no signing team. Simulator builds are ad hoc signed (`CODE_SIGN_IDENTITY=-`).

## Unverified

None of the following has run. It needs a Mac with Xcode:

- The Runner release workflow has never run (GitHub Actions is unavailable on this account). It passes
  `actionlint`, and `build-release.sh` and `verify-release.py` have run together on Linux with stand-ins for
  `xcodebuild`, `xcrun` and `ditto`, but nothing about the real build, the Xcode path on `macos-15`, the smoke test
  or the release upload has been seen. The verifier's assumptions about the real `.xctestrun` (it refers to
  `__TESTROOT__` and has no `/Users/` or `DerivedData` paths) are unconfirmed.

- The Xcode project opens and builds, the local package links, and `build-for-testing` produces the archive layout
  described above.
- `NWListener` with `requiredLocalEndpoint` 127.0.0.1 binds the host loopback from inside the simulator.
- Main-queue dispatch while the test spins the run loop serves XCUIElement calls without deadlocking. This is the
  pattern WebDriverAgent uses.
- `record(_:)` keeps an XCUIElement failure from ending the test while `continueAfterFailure` is true.
- `XCUIElementSnapshot.hasFocus` on iOS, the screen geometry from `UIScreen.main` in the runner process, and
  whether coordinates stay correct in landscape.
- Finding the foreground app (see [Protocol](#protocol-devicelab-guest1-over-loopback-http)).
- Running against a device in a private device set (see [Device sets](#device-sets-a-known-risk-for-dl-13)).
