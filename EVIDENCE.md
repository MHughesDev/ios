# Orbit Mobile verification record

This record links the checked changes for the [roadmap](ROADMAP.md). A green browser run covers Chromium on a Linux runner. It does not establish physical device support or publish a release.

Simulator lifecycle, readiness, session control and the owned application fixture moved to DeviceLab under [ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md): its `ios_sim` engine absorbed the readiness states, and the owned probe app lives there as DeviceLabProbe. Their evidence is recorded in [DeviceLab](https://github.com/MHughesDev/device_lab). The historical work in this repository ([#5 Readiness](https://github.com/MHughesDev/ios/issues/5), [#6 Selection](https://github.com/MHughesDev/ios/issues/6), [#8 Simulator recovery](https://github.com/MHughesDev/ios/issues/8), [#9 Session control](https://github.com/MHughesDev/ios/issues/9) and [#10 Application matrix](https://github.com/MHughesDev/ios/issues/10)) remains in git history and the linked issues.

## Everyday use

| Work | Evidence | Limits |
| --- | --- | --- |
| [#2 Styles](https://github.com/MHughesDev/ios/issues/2) | [Catalog tests](https://github.com/MHughesDev/ios/pull/15) and [run](https://github.com/MHughesDev/ios/actions/runs/49177158813) cover saved IDs, numeric versions such as 18.10 and unknown future numbers. | A minimum version comparison cannot predict app compatibility. |
| [#3 Navigation](https://github.com/MHughesDev/ios/issues/3) | [Home, Back and Recents](https://github.com/MHughesDev/ios/pull/25) passed the [browser build](https://github.com/MHughesDev/ios/actions/runs/49178603621/job/151285841951). The separate [switcher test](tests/switcher.py) passed locally in Chromium for touch and keyboard. | Draft retention during tool switching does not guarantee recovery after a crash. |
| [#4 Layout](https://github.com/MHughesDev/ios/issues/4) | [Responsive overlay](https://github.com/MHughesDev/ios/pull/21) and [browser run](https://github.com/MHughesDev/ios/actions/runs/49177913782/job/151283631592) exercise phone and tablet viewports, rotation and reduced motion. | Resizing Chromium cannot verify a physical device keyboard or Safari. |
| [#7 Packaging](https://github.com/MHughesDev/ios/issues/7) | [Package checks](https://github.com/MHughesDev/ios/pull/18) and [run](https://github.com/MHughesDev/ios/actions/runs/49177576046) exercise the pin, output files, keyboard focus and independent notes after reload. | Check the final candidate against the [full matrix](TESTING.md). |

## Shared shell pin rollback

- A Linux rollback rehearsal of the overlay pin rebuilt [mobile b09c4b3](https://github.com/MHughesDev/ios/commit/b09c4b3) with [Mac c472996](https://github.com/MHughesDev/mac/commit/c472996) and passed the profile and Chromium smoke checks.
- After the [shared contract pin](https://github.com/MHughesDev/ios/pull/27), a Linux rollback rehearsal rebuilt [mobile 73d827b](https://github.com/MHughesDev/ios/commit/73d827b) from a separate checkout with [Mac 16c15629](https://github.com/MHughesDev/mac/commit/16c15629). The pin check, package build, keyboard, touch, independent note reload and Chromium smoke passed. See [pin recovery](RECOVERY.md).

Before claiming everyday readiness, record offline reload, recovery of a draft after interrupted writes, and the [performance measurements](TESTING.md). Publish only redacted results.
