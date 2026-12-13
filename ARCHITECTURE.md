# Orbit Mobile architecture and behavior

Read the [accepted architecture decisions](DECISIONS.md) before changing shared boundaries. They govern implementation direction.


## Boundaries

Own mobile profiles, touch interactions, the native device picker and Simulator lifecycle. Mac owns shared rendering, storage, build tools and host discovery. Treat the mac submodule as read-only. Request upstream changes by issue and adopt reviewed commits in pin PRs. The [sibling project](https://github.com/MHughesDev/mac) is the only related public project needed for this design. No proprietary orchestration code, billing, credentials or private fixtures belong here.

## Current execution path

`python mac/orbit/build.py` copies the shared HTML, CSS and JavaScript plus this client’s profiles into dist. The browser loads profiles first and selects its family. A single state record at `orbit/mobile/1` holds items and the active index. Notes, task text, elapsed time, start timestamp, wallpaper and icon preferences belong to each item. Origin storage is plaintext and shared between tabs. Use one tab today.

The command launcher invokes simulator.py. Inventory joins installed iOS runtime identifiers to available devices, sorts versions numerically and passes the chosen UDID to simctl. The shell and Simulator have separate data stores and lifetimes.

## Target design for M1 and M2

| Component | Required behavior | Failure policy |
| --- | --- | --- |
| Shell | Render from active workspace ID and capability flags. Each action has a keyboard path. | Unknown profile opens recovery with its original ID visible. |
| Workspace store | Validate changes before commit. Save drafts on edit, flush on switch and expose a saved indicator only after success. | Keep unsaved text in memory and offer export or retry. Never clear data on parse failure. |
| Tool lifecycle | Open, focus, suspend, resume and close by stable tool ID. Scope timers and drafts to one workspace. | Closing a view keeps saved content. Destructive actions provide undo or explicit confirmation. |
| Client overlay | Supply platform-specific presentation via the [shared contract](INTEGRATION.md). | Missing optional assets retain the baseline shell. Incompatible contracts fail before migration. |
| Native adapter | Probe locally on explicit request. Report prerequisites before work starts. | Decline unsupported actions without changing the host or substituting another target. |

### Storage transition owned by Mac

Move to a family-scoped v2 record with schema, revision, activeId and workspaces keyed by generated IDs. Preserve each item's profile, target, note, tasks, night, alt, start and duration. Use a validated copy of v1, write v2 separately, read it back and compare before switching. Never erase v1 automatically. On migration failure leave the original untouched. Refuse writes from stale tabs and offer reload or export. Serialize writers using Web Locks where available and keep single-tab support elsewhere. A downgrade reads its previous store. Warn that later edits require export before rolling back.

### Navigation and native lifecycle

Keep home, recent apps, focused app and modal state per workspace. Back dismisses the top modal first. Home suspends the current tool. Restore scroll and draft state after rotation. Native inventory is refreshed before mutation. Join by runtime ID and UDID, never display name. Observe requested → booting → booted → shutdown or failed. Attach to an already booted selection without taking ownership. Never erase or shut down a pre-existing session on exit.

## Later isolation boundary

Treat browser workspaces as logical separation only. Before running third-party software, require an audited per-session sandbox, resource limits, explicit filesystem grants, default-deny network and crash cleanup. Keep native execution outside the web process. No public control listener or unrestricted shell. Record design changes affecting storage, public interfaces, permission scope or dependencies in an architecture decision with alternatives, tests and rollback.
