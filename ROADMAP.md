# Orbit Mobile delivery roadmap

Milestones are ordered by evidence, with no promised dates. These are planned capabilities. [Current behavior](VISION.md) and [open work](TASKS.md) are tracked separately.

## [M1 · Everyday mobile](https://github.com/MHughesDev/ios/milestone/1)

**Exit demonstration.** Complete daily tasks one-handed and switch workspaces safely.

- [Separate workspace style from installed runtime](https://github.com/MHughesDev/ios/issues/2) — 17.5.1, 18.10, 26 and unknown future targets compare correctly. A new catalog never changes an existing workspace or announces native support.
- [Build a touch-first home and app switcher](https://github.com/MHughesDev/ios/issues/3) — Switch Notes to Tasks and back with a retained draft. Confirm all gestures have tap and keyboard alternatives and the phone works without hover.
- [Adapt the layout to phones and tablets](https://github.com/MHughesDev/ios/issues/4) — At 320×568, 390×844, 844×390 and 1024×768 no primary action clips. Test an open keyboard, larger text and reduced motion.
- [Report native readiness](https://github.com/MHughesDev/ios/issues/5) and [make simulator selection resilient](https://github.com/MHughesDev/ios/issues/6) — moved to [DeviceLab](https://github.com/MHughesDev/device_lab).
- [Verify clean installs and mobile accessibility](https://github.com/MHughesDev/ios/issues/7) — Clean checkout builds the pinned shell. A missing pin yields actionable guidance. Two mobile profiles retain independent notes after reload.

## M2 · Simulator reliability and M3 · Connected sessions: moved to DeviceLab

Native lifecycle (exact runtime and device selection, recovery) and agent control (addressed sessions, revocation, takeover) are host concerns. They now live in [DeviceLab](https://github.com/MHughesDev/device_lab) under [ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md). The original milestones ([M2](https://github.com/MHughesDev/ios/milestone/2), [M3](https://github.com/MHughesDev/ios/milestone/3)) and issues [#8](https://github.com/MHughesDev/ios/issues/8) and [#9](https://github.com/MHughesDev/ios/issues/9) are kept for history.

## [M4 · Application research](https://github.com/MHughesDev/ios/milestone/4)

**Exit demonstration.** Validate an owned mobile application across documented simulator targets and publish limits. The owned probe app and its host-side tests moved to DeviceLab as DeviceLabProbe; the matrix is recorded there.

- [Publish a simulator application compatibility matrix](https://github.com/MHughesDev/ios/issues/10) — Show install, launch, interaction, restart and cleanup for every claimed combination. Record unavailable runtimes as untested. Never infer physical-device support.

## Beyond M4

Expand measured application coverage one workflow at a time. Prioritize everyday productivity, document handling and accessibility before specialized graphics and proprietary services. Require a separate decision record for third-party execution, hardware emulation or a bootable distribution. Continue delivering the usable browser environment even if the runtime research fails. A negative result must be preserved with its reproducer and cannot be advertised as support.
