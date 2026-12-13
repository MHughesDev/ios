# Orbit Mobile test and release gates

## Fresh checkout

Run from the repository root with Node 22, Python 3.12 and Chromium. Use an isolated Python environment. On systems without a browser installation use the Playwright-managed Chromium.

```sh
git submodule update --init
python -m pip install playwright==1.55.0
python -m playwright install chromium
node --test test.js
python -m unittest
python tests/mobile/check.py
python smoke.py
python tests/switcher.py
```

For a fast checkout check before installing Playwright, run `python tests/mobile/check.py --pin-only`. The full command checks the exact Mac gitlink and a missing-pin fixture, builds the browser package with its license, rejects unexpected entries and checks keyboard access, touch activation and isolated notes after reload at 390×844. Run it on a fresh recursive clone. If package files are stale, inspect them and retry from a clean checkout.

The smoke harness serves dist on ephemeral loopback. Keep the default screenshot unchanged unless intentionally refreshing it with UPDATE_PREVIEW=1. Review the rendered page. Record dependency, platform and skipped checks in every PR.

## Acceptance matrix

| Scenario | Required observation |
| --- | --- |
| Existing smoke | Create every profile, reject a different major, compare a patch, change settings, reload the original note and completed task. |
| Workspace durability | Legacy fixture, empty state, Unicode, long title, invalid storage and denied writes preserve recovery options. Never overwrite a different workspace. |
| Accessibility | Tab through primary actions, operate with Enter and Escape, restore focus and verify visible text at 200% zoom and reduced motion. |
| Layout | 320×568, 390×844, 844×390 and 1024×768. Rotate during entry, open keyboard and confirm reachable controls. |
| Host failure | Missing submodule, missing Xcode, no device, duplicate names, cancellation, boot timeout and an obsolete UDID must give actionable feedback. |
| Control milestone | Under concurrent activity pause input, revoke grants, restart and validate no leaked frames or commands between sessions. |

Only the existing tests run automatically today. Add the applicable matrix cases with each feature. Before claiming everyday readiness test an offline reload after installation, failed storage and recovery of a real draft. For performance, record median of five cold starts on a reference 8 GB machine, targeting a usable local UI in two seconds. Measure input-to-paint p95 under 100 ms for 100 built-in tool actions. Record the host and any misses. Exclude native boot time and report it separately.

The macOS job discovers devices, boots an available shutdown iPhone, captures a screenshot and shuts it down. This does not verify picker focus or third-party apps. Manually verify the picker on a Mac, cancel once and test an already booted device. Only stop devices started by that test.

## Delivery

Submit a scoped PR with issue, checks, supplied evidence, migration impact and rollback. Wait for the browser and simulator job to pass on the exact head. The deployment job is intentionally skipped for PRs. Merge after review and check main. A release uses the verified static artifact. Only deploy when requested via manual dispatch on main with Pages configured. Smoke the published URL and revert via PR to the last verified build on regression. No automatic production updates, telemetry or private uploads.
