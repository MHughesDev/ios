# Observe-only mobile integration fixture

This contract fixture has no live browser connection, Simulator connection, agent transport or permission UI. It verifies the mobile adapter against the pinned Mac broker with in-memory test data. Run `python -m unittest test_mobile_control`.

| Target | Identity checked at each observation | Data returned |
| --- | --- | --- |
| Browser | Mobile family and exactly one saved workspace ID at the foreground index | Browser, home or tool |
| Simulator | Exactly one matching UDID plus selected developer directory, runtime and device type | Simulator, lifecycle state |

Both adapters declare only `observe`. Input, app content, screens, host commands and device power controls are unavailable. Stopping an observation releases the binding. It leaves the underlying workspace and phone alone.

Use one trusted `MobileSessions` instance per broker. A human must first select the target. Pass only an in-memory snapshot callback returning a monotonic timestamp and the shell snapshot or Simulator inventory. Refresh snapshots outside the broker, which holds its lock during observation. Stop through `MobileSessions.stop` on a target change, lost connection or teardown. Do not silently replace the selected identity or issue grants from selection code.

The broker assigns an opaque session ID. A separate trusted human action grants observation to one connection with an expiry. Revocation, takeover, pause and disconnect invalidate that permission. Releasing takeover requires new consent. Missing, ambiguous, stale (over two seconds old) or changed snapshots permanently expire the adapter on observation. Stop and reselect to continue. A future live integration must also invalidate bindings on every selection change, even between observations, and verify the transport and consent path before advertising support.
