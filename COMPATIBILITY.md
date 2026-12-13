# Orbit Mobile compatibility policy

## Three independent decisions

| Decision | Source of truth | Meaning |
| --- | --- | --- |
| Interface | Mobile style 17, 18 or 26 plus immutable revision | Original look and interaction choices |
| Comparison target | Manually supplied numeric version | Compare major, minor and patch, treating missing components as zero |
| Execution | Active Xcode, installed runtime, device type, UDID and application build | Only measured combinations can be advertised |

A target like 18.10 is greater than 18.9. A target of 17.5 does not meet 17.5.1. Reject invalid input. A passing minimum does not establish executable, graphics, service or hardware compatibility. Workspace creation keeps the initial target within the selected style major. Versions allows temporary comparisons across majors independently of runtime choice. Never change installed software or rewrite the chosen profile when the user edits a comparison.

## Mobile catalog contract

Each checked-in style has a stable ID of the form `mobile-<version>-r<visualRevision>`. The family is `mobile`. The major version describes visual inspiration only. The catalog, style objects and their `uiFeatures` arrays are frozen. Append a new revision to change an existing style and explicitly review which entry is last, since new workspaces default to that entry.

| Saved style | UI flags |
| --- | --- |
| `mobile-17-r1` | `color-icons` |
| `mobile-18-r1` | `color-icons`, `dark-icons` |
| `mobile-26-r1` | `color-icons`, `translucent-controls`, `clear-icons` |

The current shared renderer selects controls by style generation. The flags describe the options available to mobile overlays. They convey no execution capabilities. The existing `compare(target, minimum)` helper accepts numeric strings across majors, including future versions. It reports only `meets`, `below` or `invalid`, without changing a workspace or asking Xcode for a device.

## Maintaining one UI across generations

At each release and when a new platform version is announced, check public documentation and inventory supported hosts. Open a tracking issue for new features and deprecated behavior. Do not infer the latest OS from a marketing label. Keep existing workspace IDs pinned. Give new workspaces the latest tested default. Offer upgrades on a copy with a rollback path. A new style requires a new revision, visual and accessibility tests and explicit compatibility notes. A beta stays opt-in. Unknown versions remain unverified.

Refresh Xcode inventory before each launch and after component changes. List available iOS runtimes in numeric order, identify exact devices and distinguish an installed runtime without devices from one that is missing. Show the Xcode setup path when needed. Offer a different device only with explicit selection. Never download a runtime, erase data or change Xcode automatically. A simulator build is distinct from an App Store package or a physical phone build.

## Evidence record

Publish one row per app build and workflow in release notes. Include date, source revision, host OS and CPU, engine and runtime versions, app version or owned fixture hash, steps, expected outcome, observed outcome, limitations and reproducible CI link. Remove private paths and device identifiers.

- **Verified** means the named workflow passed on that exact combination.
- **Partial** lists the steps that worked and failed.
- **Unsupported** requires a known blocker and a useful explanation.
- **Untested** covers every other combination, including missing hardware.

Research uses owned or explicitly licensed fixtures and published interfaces. Keep a provenance record for each dependency. Never bundle proprietary frameworks, system images, account material or protected application binaries. Stop for licensing review before redistributing new third-party material. No claims of universal compatibility.

## Browser navigation

Use Home or Back to return to the launcher. Back is disabled on the launcher. Recents lists the current workspace's tools in most-recent-first order. Choose one to reopen it, or use Close or Escape to return focus to Recents. On a touchscreen, swipe up from the navigation bar for Home or left for Recents. Every navigation action is a button accessible by touch, mouse or keyboard.

The shared shell saves note text. The mobile client retains Notes selection and scroll position, recent tools and unsubmitted Tasks input across tool changes in the same tab. Reloading may clear that temporary state. These controls operate browser tools only. Run `python tests/switcher.py` after building to check the phone and wider layout in Chromium.
