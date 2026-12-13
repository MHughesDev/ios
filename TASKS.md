# Orbit Mobile working queue

Check [open issues](https://github.com/MHughesDev/ios/issues?q=is%3Aissue%20is%3Aopen) against the [verification record](EVIDENCE.md). The six lanes below describe the original [M1 · Everyday mobile](https://github.com/MHughesDev/ios/milestone/1) scope. The session lead owns integration. Use up to six contributors total when available. One active issue, branch and isolated worktree per contributor. Check issue comments and open PRs for ownership before starting. If working alone, follow the merge order below.

## Lane 1 · [Separate workspace style from installed runtime](https://github.com/MHughesDev/ios/issues/2)

**Own** profiles.js and mobile profile tests.

Preserve all saved IDs and add explicit family, visual revision and supported UI features. Keep the numeric comparison purely advisory.

**Prove** 17.5.1, 18.10, 26 and unknown future targets compare correctly. A new catalog never changes an existing workspace or announces native support.

## Lane 2 · [Build a touch-first home and app switcher](https://github.com/MHughesDev/ios/issues/3)

**Own** Mobile client.js and interaction fixtures.

Build a mobile overlay for the shared shell. Start against a standalone fixture while the shared overlay hook is pending. Provide Home, recent tools and explicit back controls.

**Prove** Switch Notes to Tasks and back with a retained draft. Confirm all gestures have tap and keyboard alternatives and the phone works without hover.

## Lane 3 · [Adapt the layout to phones and tablets](https://github.com/MHughesDev/ios/issues/4)

**Own** Mobile client.css and visual fixtures.

Implement safe areas, keyboard insets, portrait and landscape layouts, tablet split layout and reduced transparency. Use the shared tokens with defaults.

**Prove** At 320×568, 390×844, 844×390 and 1024×768 no primary action clips. Test an open keyboard, larger text and reduced motion.

## Lane 4 · [Report native readiness with actionable fixes](https://github.com/MHughesDev/ios/issues/5)

**Own** New readiness.py and fixture tests.

Return separate states for unsupported host, missing dependency, missing Xcode, missing runtime and no available devices. Offer the browser workspace in every blocked state.

**Prove** Simulate all blocked states without changing settings or downloading anything. Show the selected Xcode installation on success without logging user paths.

## Lane 5 · [Make simulator selection resilient](https://github.com/MHughesDev/ios/issues/6)

**Own** simulator.py and test_simulator.py.

Refresh inventory immediately before actions. Preserve exact UDID and runtime identity. Detect removed devices, duplicate names, shutdown in progress and timeouts.

**Prove** Use fixtures with two same-name phones and multiple runtimes. Cancellation, stale IDs and failed boots never start or stop another device.

## Lane 6 · [Verify clean installs and mobile accessibility](https://github.com/MHughesDev/ios/issues/7)

**Own** New tests/mobile and browser CI.

Exercise recursive clone, missing submodule instructions, keyboard focus, touch controls and saved-state isolation. Keep native CI intact.

**Prove** Clean checkout builds the pinned shell. A missing pin yields actionable guidance. Two mobile profiles retain independent notes after reload.

## Merge order and coordination

Start all six lanes with independent fixtures. Land profiles, readiness and simulator selection first. Confirm the Mac overlay hook exists on a merged upstream revision and adopt it by a separate tested pin PR before connecting the new layout and navigation. Merge layout, navigation and final browser regressions in that order. The lead coordinates simulator.py imports and workflow changes. The [first overlay pin](https://github.com/MHughesDev/ios/pull/19) landed after Mac #15. Consult the [verification record](EVIDENCE.md) before claiming a lane.

Do not postpone tests to lane 6. Each feature ships its own regression test. A lane that needs another repo should link the blocking issue, keep independent tests moving and avoid temporary forks of shared code. Report the issue number, touched paths, tests, PR, merge SHA and any blocker at handoff.

## Next milestones

- [M2 · Simulator reliability](https://github.com/MHughesDev/ios/milestone/2) starts with [Adopt the reviewed shared shell and validate native recovery](https://github.com/MHughesDev/ios/issues/8).
- [M3 · Connected sessions](https://github.com/MHughesDev/ios/milestone/3) starts with [Integrate consent-based mobile session control](https://github.com/MHughesDev/ios/issues/9).
- [M4 · Application research](https://github.com/MHughesDev/ios/milestone/4) starts with [Publish a simulator application compatibility matrix](https://github.com/MHughesDev/ios/issues/10).

## Cross-project gates

M1 requires a first pin after Mac #2 lands its optional mount, open, home and switch hooks. The mobile lead opens that pin-only PR before merging #4 and #3. Do not wait for M2. In M2, Mac #8 publishes a full candidate contract. Adopt it through a separate pin and report mobile #8 results before both projects close the milestone. For M3, start mobile #9 with the Mac #9 fixture and merge after the supported upstream interface lands.
