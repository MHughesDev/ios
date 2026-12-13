# Local Simulator lifecycle

Use the [launcher](README.md) on a Mac with a selected full Xcode installation. Each selection snapshots the developer directory, runtime identifier, model and UDID. Orbit checks the active inventory again before boot or explicit shutdown. Reopen the picker if the device disappears, its identity changes or the operation is busy. Identical display names do not determine identity.

One operation per UDID is allowed per local user. Different devices can proceed independently. These locks coordinate Orbit processes only. Simulator or Xcode can still change device state outside Orbit.

Opening a booted device attaches without restarting it. A successful boot command grants ownership for cleanup during disposable CI tests. Ordinary launcher exits leave the selected device running. A failed or timed-out command reports a request ID and observed state where possible. Recheck the local device inventory before choosing whether to retry. No automatic boot retry occurs.

Only explicit stop requests or cleanup of a test-owned device initiate shutdown. Never post local inventory, screenshots, names, personal paths or UDIDs in a public issue. CI reports stage names and counts only.
