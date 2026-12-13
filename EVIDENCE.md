# Orbit Mobile verification record

This record links the checked changes for the [roadmap](ROADMAP.md). A green browser run covers Chromium on a Linux runner. The separate macOS job exercises Apple’s Simulator on a disposable runner. Neither job establishes physical device support or publishes a release.

## Everyday use

| Work | Evidence | Limits |
| --- | --- | --- |
| [#2 Styles](https://github.com/MHughesDev/ios/issues/2) | [Catalog tests](https://github.com/MHughesDev/ios/pull/15) and [run](https://github.com/MHughesDev/ios/actions/runs/49177158813) cover saved IDs, numeric versions such as 18.10 and unknown future numbers. | A minimum version comparison cannot predict app compatibility. |
| [#3 Navigation](https://github.com/MHughesDev/ios/issues/3) | [Home, Back and Recents](https://github.com/MHughesDev/ios/pull/25) passed the [browser build](https://github.com/MHughesDev/ios/actions/runs/49178603621/job/151285841951). The separate [switcher test](tests/switcher.py) passed locally in Chromium for touch and keyboard. | Draft retention during tool switching does not guarantee recovery after a crash. |
| [#4 Layout](https://github.com/MHughesDev/ios/issues/4) | [Responsive overlay](https://github.com/MHughesDev/ios/pull/21) and [browser run](https://github.com/MHughesDev/ios/actions/runs/49177913782/job/151283631592) exercise phone and tablet viewports, rotation and reduced motion. | Resizing Chromium cannot verify a physical device keyboard or Safari. |
| [#5 Readiness](https://github.com/MHughesDev/ios/issues/5) | [Read-only diagnostics](https://github.com/MHughesDev/ios/pull/16) and [run](https://github.com/MHughesDev/ios/actions/runs/49177169056) cover blocked and available inventory fixtures. | An available phone may still fail to boot. |
| [#6 Selection](https://github.com/MHughesDev/ios/issues/6) | [Identity checks](https://github.com/MHughesDev/ios/pull/17) and [run](https://github.com/MHughesDev/ios/actions/runs/49177207639) cover stale identity, cancellation, locking and cleanup. | External Xcode operations do not participate in Orbit locks. |
| [#7 Packaging](https://github.com/MHughesDev/ios/issues/7) | [Package checks](https://github.com/MHughesDev/ios/pull/18) and [run](https://github.com/MHughesDev/ios/actions/runs/49177576046) exercise the pin, output files, keyboard focus and independent notes after reload. | Check the final candidate against the [full matrix](TESTING.md). |

## [#8 Simulator recovery](https://github.com/MHughesDev/ios/issues/8)

- The [reviewed overlay pin](https://github.com/MHughesDev/ios/pull/19) supports [same-name fixture tests](https://github.com/MHughesDev/ios/pull/20) with a [passing run](https://github.com/MHughesDev/ios/actions/runs/49177820471).
- [Observer reattachment](https://github.com/MHughesDev/ios/pull/23) passed on [iPhone-17-Pro, iOS 26.5, Xcode 26.6 (17F113)](https://github.com/MHughesDev/ios/actions/runs/49178347612/job/151285019056). A fresh observer captured a second frame under the original lock. The runner had no other running device.
- [Client attachment](https://github.com/MHughesDev/ios/pull/26) tests a prebooted harness phone in a [separate run](https://github.com/MHughesDev/ios/actions/runs/49178871839/job/151286722118). Check a pre-existing phone and process restart on a Mac using [the recovery guide](RECOVERY.md).
- A separate Linux rollback rehearsal of the overlay pin rebuilt [mobile b09c4b3](https://github.com/MHughesDev/ios/commit/b09c4b3) with [Mac c472996](https://github.com/MHughesDev/mac/commit/c472996) and passed the profile and Chromium smoke checks.
- The [shared contract pin](https://github.com/MHughesDev/ios/pull/27) passed [client reattachment on merged 1c3f35a](https://github.com/MHughesDev/ios/actions/runs/49179630691/job/151289153500) on iPhone-17-Pro, iOS 26.5 and Xcode 26.6 (17F113). Client cleanup left the harness phone booted. Only the owner shut it down. A Linux rollback rehearsal rebuilt [mobile 73d827b](https://github.com/MHughesDev/ios/commit/73d827b) from a separate checkout with [Mac 16c15629](https://github.com/MHughesDev/mac/commit/16c15629). The pin check, package build, keyboard, touch, independent note reload and Chromium smoke passed. The rehearsal did not change main or run Xcode.

## Session control and application research

- [#9 Session control](https://github.com/MHughesDev/ios/issues/9) uses [observe-only adapters](https://github.com/MHughesDev/ios/pull/31) with the [Mac broker](https://github.com/MHughesDev/mac/pull/22). The [one-time status command](MOBILE_CONTROL.md) passed concurrent revocation and terminal approval tests with synthetic inventory. The live picker still needs manual confirmation on a Mac. No input or persistent agent connection is available.
- [#10 Application matrix](https://github.com/MHughesDev/ios/issues/10) tracks the [owned probe](https://github.com/MHughesDev/ios/pull/22). See the [native workflow](https://github.com/MHughesDev/ios/actions/runs/49179391137/job/151288393260) for per-runtime results. A passing launcher test provides no evidence about installation or app interaction.

Before claiming everyday readiness, record real-device interaction, offline reload, recovery of a draft after interrupted writes, and the [performance measurements](TESTING.md). Publish only redacted results. Keep personal inventory, paths, frames and raw device logs local.
