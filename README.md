# Orbit Mobile

A local mobile workspace for everyday notes, tasks and timing, with a separate launcher for Apple’s iOS Simulator on a Mac.

![Mobile workspace](preview.png)

## Engineering handoff

**[Start your session here](START_HERE.md)** for the lead assignment, merge order and six ready-to-use prompts.

Start with [agent instructions](AGENTS.md) and the [six workstreams](TASKS.md). The [roadmap](ROADMAP.md) links the milestones and acceptance criteria.

[Product vision](VISION.md) · [Architecture](ARCHITECTURE.md) · [Decisions](DECISIONS.md) · [Design](DESIGN.md) · [Integration](INTEGRATION.md) · [Compatibility](COMPATIBILITY.md) · [Testing](TESTING.md)

## Start here

Use Git and Python 3.10 or newer. The shared shell, build tool and Mac host adapter come from a pinned [Orbit Desktop](https://github.com/MHughesDev/mac) submodule. GitHub source ZIPs omit submodules. For browser use you can also download the orbit-mobile artifact from a successful Actions run and open index.html.

```sh
git clone --recurse-submodules https://github.com/MHughesDev/ios.git
cd ios
python mac/orbit/build.py
python -m http.server 8081 --directory dist --bind 127.0.0.1
```

Open http://127.0.0.1:8081. Choose **+** for a workspace inspired by iOS 17, 18 or 26. **Versions** checks only the minimum OS number. Local data is unencrypted browser storage. Use one tab and save important notes separately.

## Check native readiness

Run `python3 readiness.py` from a checkout to check the Mac dependency, host, selected Xcode version and build, available iOS runtimes and devices. Exit 0 indicates an available device, without asserting that it can boot. Exit 1 gives a next step and a browser alternative. The check does not boot a device, download tools or change settings. Paths, names, device IDs and raw tool errors stay out of the report.

## Native mode on a Mac

Install full Xcode, finish its first launch and select it in Xcode settings. Install the desired iOS runtime in Components and add a phone or tablet in Devices and Simulators. Open **Open Simulator.command** or run `python3 simulator.py`. Choose a device to boot it and open Apple's Simulator. If Simulator is already running, select the booted device in its Window menu.

- `python3 simulator.py list` discovers available devices from the active Xcode each time, including newly installed runtimes.
- `python3 simulator.py open UDID` starts one exact device.
- `python3 simulator.py stop UDID` shuts it down without deleting its data.

Simulator runs compatible simulator builds. It does not provide general App Store or physical iPhone binary support. The browser workspace runs independently and cannot boot Xcode on Windows or Linux.

## Maintaining the dependency

After pulling changes run `git submodule update --init`. To adopt an upstream change, review the Mac main commit and update the submodule pointer in a dedicated PR. Keep old profile IDs. Run `node --test test.js`, `python -m unittest`, the build command above and `python smoke.py` with Playwright and Chromium installed. CI also boots an iPhone on a macOS runner. The browser artifact contains only dist. To publish after merge, enable GitHub Actions as the Pages source and dispatch **Verify and package** on main.

Apache-2.0. No affiliation with Apple.
