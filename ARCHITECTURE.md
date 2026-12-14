# Orbit Mobile architecture and behavior

Read the [accepted architecture decisions](DECISIONS.md) before changing shared boundaries. They govern implementation direction.


## Boundaries

Own mobile profiles, touch interactions and the mobile presentation overlay. Mac owns shared rendering, storage and build tools. Treat the mac submodule as read-only. Request upstream changes by issue and adopt reviewed commits in pin PRs. The [sibling project](https://github.com/MHughesDev/mac) is the only related public project needed for this design. No proprietary orchestration code, billing, credentials or private fixtures belong here.

[DeviceLab](https://github.com/MHughesDev/device_lab) owns everything on the host side: iOS Simulator devices and their lifecycle, host readiness, agent access (control, consent, takeover, MCP and audit) and the host-side tests that prove a device works. Under [ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md) this repository's future role is the iOS UI runner that runs inside a DeviceLab simulator and speaks DeviceLab's guest protocol. The runner is not built yet. The fate of the Orbit web shell is an open question in that ADR.

## Current execution path

`python mac/orbit/build.py` copies the shared HTML, CSS and JavaScript plus this client’s profiles into dist. The browser loads profiles first and selects its family. A single state record at `orbit/mobile/1` holds items and the active index. Notes, task text, elapsed time, start timestamp, wallpaper and icon preferences belong to each item. Origin storage is plaintext and shared between tabs. Use one tab today.

The repository contains no native launcher. Real iOS Simulator devices run in DeviceLab.

## Target design for M1

| Component | Required behavior | Failure policy |
| --- | --- | --- |
| Shell | Render from active workspace ID and capability flags. Each action has a keyboard path. | Unknown profile opens recovery with its original ID visible. |
| Workspace store | Validate changes before commit. Save drafts on edit, flush on switch and expose a saved indicator only after success. | Keep unsaved text in memory and offer export or retry. Never clear data on parse failure. |
| Tool lifecycle | Open, focus, suspend, resume and close by stable tool ID. Scope timers and drafts to one workspace. | Closing a view keeps saved content. Destructive actions provide undo or explicit confirmation. |
| Client overlay | Supply platform-specific presentation via the [shared contract](INTEGRATION.md). | Missing optional assets retain the baseline shell. Incompatible contracts fail before migration. |

### Storage transition owned by Mac

Move to a family-scoped v2 record with schema, revision, activeId and workspaces keyed by generated IDs. Preserve each item's profile, target, note, tasks, night, alt, start and duration. Use a validated copy of v1, write v2 separately, read it back and compare before switching. Never erase v1 automatically. On migration failure leave the original untouched. Refuse writes from stale tabs and offer reload or export. Serialize writers using Web Locks where available and keep single-tab support elsewhere. A downgrade reads its previous store. Warn that later edits require export before rolling back.

### Navigation

Keep home, recent apps, focused app and modal state per workspace. Back dismisses the top modal first. Home suspends the current tool. Restore scroll and draft state after rotation.

## Later isolation boundary

Treat browser workspaces as logical separation only. Before running third-party software, require an audited per-session sandbox, resource limits, explicit filesystem grants, default-deny network and crash cleanup. No public control listener or unrestricted shell. Record design changes affecting storage, public interfaces, permission scope or dependencies in an architecture decision with alternatives, tests and rollback.
