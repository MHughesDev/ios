# Orbit Mobile delivery roadmap

Milestones are ordered by evidence, with no promised dates. These are planned capabilities. [Current behavior](VISION.md) and [open work](TASKS.md) are tracked separately.

## [M1 · Everyday mobile](https://github.com/MHughesDev/ios/milestone/1)

**Exit demonstration.** Complete daily tasks one-handed, switch workspaces safely and explain native availability.

- [Separate workspace style from installed runtime](https://github.com/MHughesDev/ios/issues/2) — 17.5.1, 18.10, 26 and unknown future targets compare correctly. A new catalog never changes an existing workspace or announces native support.
- [Build a touch-first home and app switcher](https://github.com/MHughesDev/ios/issues/3) — Switch Notes to Tasks and back with a retained draft. Confirm all gestures have tap and keyboard alternatives and the phone works without hover.
- [Adapt the layout to phones and tablets](https://github.com/MHughesDev/ios/issues/4) — At 320×568, 390×844, 844×390 and 1024×768 no primary action clips. Test an open keyboard, larger text and reduced motion.
- [Report native readiness with actionable fixes](https://github.com/MHughesDev/ios/issues/5) — Simulate all blocked states without changing settings or downloading anything. Show the selected Xcode installation on success without logging user paths.
- [Make simulator selection resilient](https://github.com/MHughesDev/ios/issues/6) — Use fixtures with two same-name phones and multiple runtimes. Cancellation, stale IDs and failed boots never start or stop another device.
- [Verify clean installs and mobile accessibility](https://github.com/MHughesDev/ios/issues/7) — Clean checkout builds the pinned shell. A missing pin yields actionable guidance. Two mobile profiles retain independent notes after reload.

## [M2 · Simulator reliability](https://github.com/MHughesDev/ios/milestone/2)

**Exit demonstration.** Prove exact runtime and device selection with recovery on a real Mac.

- [Adopt the reviewed shared shell and validate native recovery](https://github.com/MHughesDev/ios/issues/8) — Record Xcode, runtime, model and commit. Verify a device already running before the test is left alone. Roll back the pin and rebuild.

## [M3 · Connected sessions](https://github.com/MHughesDev/ios/milestone/3)

**Exit demonstration.** Demonstrate two addressed sessions, revocation and safe handoff through the shared contract.

- [Integrate consent-based mobile session control](https://github.com/MHughesDev/ios/issues/9) — Run two sessions and demonstrate that revocation, stop and takeover affect only the intended target. Mark unsupported native actions unavailable.

## [M4 · Application research](https://github.com/MHughesDev/ios/milestone/4)

**Exit demonstration.** Validate an owned mobile application across documented simulator targets and publish limits.

- [Publish a simulator application compatibility matrix](https://github.com/MHughesDev/ios/issues/10) — Show install, launch, interaction, restart and cleanup for every claimed combination. Record unavailable runtimes as untested. Never infer physical-device support.

## Beyond M4

Expand measured application coverage one workflow at a time. Prioritize everyday productivity, document handling and accessibility before specialized graphics and proprietary services. Require a separate decision record for third-party execution, hardware emulation or a bootable distribution. Continue delivering the usable browser environment even if the runtime research fails. A negative result must be preserved with its reproducer and cannot be advertised as support.
