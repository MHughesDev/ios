# Orbit Mobile product vision

Give someone on a PC, tablet or phone a consistent touch workspace for daily life. They can capture an idea, finish a task and come back later.

## What someone can do today

The browser workspace runs Notes, Tasks, Timer, Settings and About. Home, Back and Recents support touch and keyboard navigation. Styles inspired by iOS 17, 18 and 26 have stable IDs. The Versions form can check a numeric requirement without changing the style. Data stays in the current browser origin.

The browser workspace is not an iOS device and cannot run iOS software. Real iOS Simulator devices run in [DeviceLab](https://github.com/MHughesDev/device_lab) ([ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md)).

See the [verification record](EVIDENCE.md) for the code, checks and limits behind each claim.

Everything below describes intended work. The [roadmap](ROADMAP.md) defines when a claim can become a release promise.

## The everyday experience

1. Open straight into the last workspace without an account, payment, compiler or onboarding survey. Offer a useful default on first use. Keep setup and diagnostics behind deliberate actions.
2. Capture a thought with one hand. Switch to Tasks, rotate the screen and return to the exact draft and caret. Give users who cannot swipe an equally short tap path.
3. Create a second workspace, choose its appearance and switch back. Preserve names, open tools, drafts and preferences independently. Make recovery possible after storage fails.
4. Optionally grant an assistant temporary access to one workspace. Display who is acting. A visible human takeover always wins.

## Long horizon

- Deliver a cohesive personal environment with accessible system controls, files, search, offline tools, import/export and an opt-in app SDK. Keep basic use independent of developer tooling and commercial products.
- Investigate mobile application compatibility independently of the shell. First establish a repeatable simulator baseline. Later evaluate a portable runtime with the Mac team using independently authored examples.
- Keep one current interface across generations. Allow deliberate historical styles. Preserve users’ existing selections and distinguish unsupported, unavailable and untested behavior.
- Use original branding, art, sounds and implementation. Reproduce useful interaction patterns with independently designed controls. Respect software licenses and keep third-party service access optional.

## Release scorecard

For each candidate record first usable screen time, successful draft recovery, keyboard-only task completion, UI regressions and tested platform combinations. Use opt-in test sessions and synthetic data. No background analytics by default. Every advertised workflow needs a repeatable demonstration and documented limits.
