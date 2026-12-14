# Orbit Mobile · accepted architecture decisions

Effective 13 December 2026. These decisions govern future implementation. [Vision](VISION.md) identifies what runs today. [Roadmap](ROADMAP.md) defines proof for later releases. New decisions must identify any superseded entry, evidence, compatibility impact and rollback. The upstream [Mac decisions](https://github.com/MHughesDev/mac/blob/main/DECISIONS.md) govern shared internals. Check the reviewed commit in the submodule before adopting upstream changes.

**Superseded 2026-12-14 in part by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md).** DeviceLab owns everything on the host side: devices and their lifecycle, host readiness, agent access and host-side tests. IOS-02, IOS-06, IOS-07 and the host parts of IOS-09 are marked below and kept as history. References to a native launcher, Simulator lifecycle or native evidence in other entries describe code that has moved to DeviceLab.

## IOS-01 · Separate the workspace and actual Simulator

Provide a useful browser experience on ordinary hardware. Keep the native launcher as a second entry point on a real Mac with Xcode. Never imply that installing the Mac submodule installs macOS, Xcode or a phone runtime. A browser session does not silently become a native session. Use distinct labels for workspace, simulator and future compatibility research.

Keep the browser usable when native tools are missing. No machine changes, provider signup, rental or automatic download. The Mac dependency is source for shared tools. It is never a substitute for Apple's host requirements.

## IOS-02 · Dependency and code ownership

**Superseded 2026-12-14 by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md).** Simulator lifecycle and the device picker belong to DeviceLab. The guest repositories share no code and take no submodules; removing the mac submodule is plan item IOS-2. The text below is kept as history.

Track one immutable Mac commit. Mobile owns the profile catalog, presentation overlay, gestures, device picker, accessible onboarding and simulator lifecycle. Shared rendering, persistence and host interfaces change upstream first. No vendored forks or edits under mac/. Review the full commit range, merge the upstream PR, then merge an isolated pin PR with a recursive fresh-clone test. Invalid pins block packaging with a specific repair instruction. Never update by following a moving branch at build time.

Use the shared Node catalog validator on checked-in mobile profiles. Keep at least the 17, 18 and 26 revision-one IDs. Do not accept external JavaScript catalogs. Test each candidate pin against existing mobile data before adoption. Publish a ready-to-open static artifact so ordinary users need no submodule knowledge.

## IOS-03 · Independent style, runtime and application dimensions

Represent user preference as a pinned profile ID and independent advisory target version. Represent a real device by active developer directory, full runtime identifier and UDID. Record application build, deployment minimum, architecture and target platform separately. Never derive the runtime from an icon style or mark an app supported from the version comparison.

Default new workspaces to the latest reviewed visual profile. Never silently upgrade an existing profile. Permit a contemporary style alongside older comparison targets once the advanced settings change lands. Catalog changes must pass persistence, numeric ordering and rollback tests. Refresh the real inventory on every picker open, after Xcode changes and immediately before mutation. List newly discovered versions without waiting for a UI redesign. Keep unknown compatibility unverified.

## IOS-04 · Touch navigation and accessibility

Model home, recent tools, active tool and modal stack separately from document state. Use one foreground view on phones. Use two panes on tablets only when each pane retains accessible controls at the user's text size. Preserve keyboard focus, selection and scroll per tool. Home suspends the view. Back dismisses the topmost layer first. Rotation reflows without resetting a draft.

Prefer semantic DOM and CSS. Keep covered views inert. Provide tap targets and keyboard equivalents for every gesture. Respect safe areas, keyboard insets, reduced motion and reduced transparency. Use original assets. Avoid an embedded desktop shrunk into a phone frame.

## IOS-05 · Storage and recovery

Adopt the Mac v2 IndexedDB contract when available, with the mobile family namespace. Until then keep the v1 storage key and single-tab support. Do not fork the migration. Strictly separate browser notes and preferences from simulator contents. Never mirror device data into browser storage. A workspace export excludes native identifiers, app binaries, credentials and personal simulator data.

Restore into a new ID and keep the source untouched on validation failure. Offer an export before downgrade. An installed browser app remains local-first and works offline for built-ins once the versioned static cache is implemented. Explicitly show when storage is limited. No automatic account sync.

## IOS-06 · Native session lifecycle

**Superseded 2026-12-14 by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md).** DeviceLab's `ios_sim` engine owns the native session lifecycle and host readiness. The text below is kept as history.

Use the active Xcode installation selected by the host. Use the Mac Python adapter and typed operations over simctl. Pass argument arrays with deadlines and report stage-specific failures. Do not rely on the first booted device or display name. Only iOS runtime entries and available phone/tablet devices may be selected. If the identity changes, cancel the pending operation and ask for a new selection.

Serialize lifecycle commands per UDID. Track request ID, observed state, ownership and timeout. Query before boot and after timeout. On timeout report the observed state without repeated boots. An attached device remains running after disconnect. Stop only a named target on explicit request or a known test-owned device in cleanup. Never erase a device during recovery. Device creation, runtime download and app install require separate user choices.

## IOS-07 · Automation and privacy

**Superseded 2026-12-14 by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md).** Agent access (leases, consent, takeover, pause, MCP and audit) belongs to DeviceLab. In-guest automation will use DeviceLab's guest protocol. The text below is kept as history.

There is no privileged web-to-Xcode bridge. Future automation uses the Mac local pipe contract with explicit capability negotiation, consent, expiry and per-device grants. Expose fewer actions when the adapter cannot guarantee human takeover. Do not advertise interactive automation until pause cancels queued input and focus cannot cross sessions. Screenshots and personal app content stay local. Omit device names, UDIDs and user paths from public reports. No global input injection or arbitrary host commands.

## IOS-08 · Evidence before compatibility claims

First prove an owned fixture in Xcode Simulator. Record the build target, runtime, device class, Xcode version and observed workflow. Compare the oldest and newest compatible available runtimes. If only one is available, mark the gap explicitly. Real-device, simulator and portable execution are different test categories. Never infer App Store compatibility.

A portable mobile runtime may share a reviewed Mac interpreter and graphics interfaces after the Mac research gate. Keep mobile application APIs separate. No external application imports until provenance, permissions, containment and resource limits are independently reviewed. Defer standalone OS work until the browser and native paths have demonstrated user value.

## IOS-09 · Offline mobile hosts

**Host parts superseded 2026-12-14 by [DeviceLab ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md).** The **Native boundary** paragraph and the native evidence in **Evidence and release gates** now belong to DeviceLab. The embedding, isolation and rollback rules for the web package stay pending the ADR's open question on the Orbit web shell. The text below is kept as history.

**Accepted 2026-12-13.** This extends IOS-01, IOS-02, IOS-05 and IOS-07. It supersedes no earlier decision. See [MAC-09](https://github.com/MHughesDev/mac/blob/main/DECISIONS.md#mac-09--offline-browser-hosts) for the shared host model.

**Delivery.** A desktop host may embed the reviewed Orbit Mobile static package as an offline web experience. Pin the mobile commit, its reviewed Mac gitlink and the exact artifact digest. Check the package against its manifest before use. Keep the license and notices. Load only the local bundle, without network dependencies, native bridges or host privileges. Reject a missing or mismatched package with a repair action. Never download a moving branch or start a Simulator as a fallback.

**Isolation.** Give each device its own persistent Chromium profile and a stable local origin. Reuse that profile only when reopening the same device. Keep one writer per profile. Separate devices must never share cookies, drafts, IndexedDB or permission grants. Preserve the selected style and saved workspace IDs across upgrades. Deleting a device requires explicit approval and affects only its profile.

**Native boundary.** Use “Orbit Mobile (web)” for the browser option. Show styles and version comparisons separately from installed Simulator runtimes. On a compatible Mac, check full Xcode, the selected runtime and exact available device before a native action. Require explicit selection and consent for the operation and recheck identity immediately before dispatch. If unavailable, explain the blocker and offer the browser as a separate choice. Never substitute a different device, version or execution mode. Browser permissions do not grant native access.

**Evidence and release gates.** The [package tests](https://github.com/MHughesDev/ios/pull/18) cover pin validation and separate notes after reload within one browser. The [native run](https://github.com/MHughesDev/ios/actions/runs/49179630691/job/151289153500) verifies Simulator reattachment. Neither result proves desktop embedding. Before advertising an embedded host, test a cold offline launch, concurrent devices with distinct data, restart recovery, denial of cross-profile reads and native calls, corrupted package rejection, and deletion and rollback of one device while the other remains usable.

**Rollback.** Disable the affected package, retain its profiles and offer a local export. Restore the last verified mobile artifact with its recorded Mac pin and digest. Open a copy first. If storage is incompatible, stop and offer recovery without overwriting or silently resetting the original.
