# Orbit Mobile handoff

Start with [AGENTS.md](AGENTS.md), [decisions](DECISIONS.md) and [the working queue](TASKS.md). Check the [verification record](EVIDENCE.md) and [open issues](https://github.com/MHughesDev/ios/issues?q=is%3Aissue%20is%3Aopen) before assigning new work. The six original M1 prompts below are preserved for regression checks. Confirm ownership in the issue and use one branch and worktree per issue. Leave the Mac submodule read-only.

Read [IOS-09 · Offline mobile hosts](DECISIONS.md#ios-09--offline-mobile-hosts) before embedding the browser package or changing native readiness.

**Original M1 merge order** — #2, #5, #6, then a pin-only PR after [Mac #2](https://github.com/MHughesDev/mac/issues/2) ships mount, open, home and switch hooks. Verify the pin from a fresh recursive clone. Land #4, #3 and #7 in order. The later M2 contract update needs a separate pin.

Each PR must link its issue and include [test evidence](TESTING.md), limitations and rollback. Merge after review and green checks, verify main and report the merge SHA. Leave blocked work open. Keep device identifiers, personal data and local paths out of public reports.

### [#2 · Profiles](https://github.com/MHughesDev/ios/issues/2)

> Lead M1 in MHughesDev/ios. Follow AGENTS.md. Own profiles.js and profile tests. Preserve saved IDs while separating visual revision, UI capabilities and minimum-version comparison. Use the pinned Mac validator. Show 17.5.1, 18.10, 26 and an unknown future version behaving correctly without upgrading a saved workspace or implying app support.

### [#3 · Home and switching](https://github.com/MHughesDev/ios/issues/3)

> Follow AGENTS.md in MHughesDev/ios. Own client.js and interaction fixtures. Build Home, Back and Recents against a fixture until the lead lands the M1 pin and #4. Show Notes → Tasks → Notes preserving a draft and selection. Test touch and keyboard alternatives, focus restoration and inactive surfaces.

### [#4 · Responsive layout](https://github.com/MHughesDev/ios/issues/4)

> Follow AGENTS.md in MHughesDev/ios. Own client.css and visual fixtures. Build phone and tablet layouts with safe areas, keyboard insets and solid surface fallbacks. Integrate after the M1 pin. Capture 320×568, 390×844, 844×390 and 1024×768. Verify no controls clip with large text or keyboard open. Check the Tasks overlay at 390×820.

### [#5 · Readiness](https://github.com/MHughesDev/ios/issues/5)

> Follow AGENTS.md in MHughesDev/ios. Own readiness.py and fixture tests. Coordinate the result interface with #6 before connecting it. Distinguish unsupported host, missing pin, missing Xcode, missing runtime and no devices. Test each fallback to the browser and a ready Mac. Do not change settings, download components or log user paths.

### [#6 · Simulator lifecycle](https://github.com/MHughesDev/ios/issues/6)

> Follow AGENTS.md in MHughesDev/ios. Own simulator.py and test_simulator.py. Integrate #5 after it lands. Recheck developer directory, runtime ID and UDID before acting. Serialize per device and reconcile timeouts. Prove cancellation, duplicate names, removal and failed boots leave other devices untouched. Include native CI evidence separately from fixtures.

### [#7 · Release coverage](https://github.com/MHughesDev/ios/issues/7)

> Follow AGENTS.md in MHughesDev/ios. Own tests/mobile and browser CI. Coordinate workflow edits with the lead. Start with baseline checks, then run against the merged M1 pin, #4 and #3. Verify recursive setup, missing-pin guidance, focus and touch navigation, and independent notes across two profiles after reload. Retain native checks and report redacted results.
