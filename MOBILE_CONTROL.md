# One-time local Simulator status

On a Mac with full Xcode and an available phone or tablet, run `python3 mobile_status.py` in an interactive terminal. Choose the device in the local picker. Type `YES` at the prompt to authorize one power-state result. Cancel the picker or press Ctrl+C before delivery to share nothing. The only successful standard output is the state, such as `Booted` or `Shutdown`.

The command checks the selected identity before granting observation, reads the inventory again outside the broker lock and revalidates before printing. The grant lasts at most ten seconds. Each inventory read must finish within two seconds. A slow first launch can exceed this limit. Check readiness and start again. The command closes its connection on success, failure or cancellation. It cannot recall a result already printed.

This uses a local in-process broker. It never boots or stops a device, captures a screen, starts a listener, authorizes another program or grants ongoing access. Browser observation is still an in-memory fixture. Run `python -m unittest test_mobile_control test_mobile_status` to check the broker and CLI with synthetic inventory, including concurrent revocation. A real picker interaction still requires a Mac.

## Adapter contract

| Target | Identity checked at each observation | Data returned |
| --- | --- | --- |
| Browser | Mobile family and exactly one saved workspace ID at the foreground index | Browser, home or tool |
| Simulator | Exactly one matching UDID plus selected developer directory, runtime and device type | Simulator, lifecycle state |

Both adapters declare only `observe`. Input, app content, screens, host commands and device power controls are unavailable. Stopping an observation releases the binding. It leaves the underlying workspace and phone alone.

Use one trusted `MobileSessions` instance per broker. A human must first select the target. Pass only an in-memory snapshot callback returning a monotonic timestamp and the shell snapshot or Simulator inventory. Refresh snapshots outside the broker, which holds its lock during observation. Stop through `MobileSessions.stop` on a target change, lost connection or teardown. Do not silently replace the selected identity or issue grants from selection code.

The broker assigns an opaque session ID. A separate trusted human action grants observation to one connection with an expiry. Revocation, takeover, pause and disconnect invalidate that permission. Releasing takeover requires new consent. Missing, ambiguous, stale (over two seconds old) or changed snapshots permanently expire the adapter on observation. Stop and reselect to continue. A future live integration must also invalidate bindings on every selection change, even between observations, and verify the transport and consent path before advertising support.
