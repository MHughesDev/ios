# Local Simulator lifecycle

Run `python3 readiness.py` before choosing a device. A `ready` result counts only unique
devices that are shut down or booted. The open picker omits devices that are being
created, starting up or shutting down. If all are busy, `devices_busy` means to wait
and run the check again. A missing or duplicate ID or unknown state gives
`probe_failed` instead. Refresh the inventory in Xcode before retrying. The list
command still shows transitions. Explicit open never substitutes another device,
and an explicit stop checks the live state under the device lock.

Use the [launcher](README.md) on a Mac with a selected full Xcode installation. Each selection snapshots the developer directory, runtime identifier, model and UDID. Orbit checks the active inventory again before boot or explicit shutdown. Reopen the picker if the device disappears, its identity changes or the operation is busy. Identical display names do not determine identity.

One operation per UDID is allowed per local user. Different devices can proceed independently. These locks coordinate Orbit processes only. Simulator or Xcode can still change device state outside Orbit.

Opening a booted device attaches without restarting it. A successful boot command grants ownership for cleanup during disposable CI tests. Ordinary launcher exits leave the selected device running. A failed or timed-out command reports a request ID and observed state where possible. Recheck the local device inventory before choosing whether to retry. No automatic boot retry occurs.

Only explicit stop requests or cleanup of a test-owned device initiate shutdown. Never post local inventory, screenshots, names, personal paths or UDIDs in a public issue. The disposable runner reports the selected hardware model code, iOS runtime version, counts and stage durations. The harness boots a disposable phone before a fresh client calls the normal headless open path under the same lock. Attach-only mode refuses to restart a lost phone. The client requests cleanup and the harness confirms its phone remains booted, captures a second frame and performs the only shutdown. It does not simulate restarting a process or reopening the picker. At completion CI checks that any initially booted devices remain running and reports when none were available. See [recovery checks](RECOVERY.md) for manual verification.
