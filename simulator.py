"""Pick an installed Simulator device on the local Mac."""
import argparse
from contextlib import contextmanager
from dataclasses import dataclass, field
import hashlib
import json
from pathlib import Path
from uuid import uuid4
import sys
from mac.orbit import host


def inventory(data):
    runtimes = {
        rt["identifier"]: rt["version"]
        for rt in data["runtimes"]
        if rt.get("isAvailable") and rt["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
    }
    rows = []
    for runtime, group in data["devices"].items():
        if runtime not in runtimes:
            continue
        for d in group:
            kind = d.get("deviceTypeIdentifier", "").split(".")[-1]
            if d.get("isAvailable") and kind.startswith(("iPhone", "iPad")):
                rows.append(dict(id=d["udid"], name=d["name"], state=d["state"],
                                 type=d.get("deviceTypeIdentifier", ""),
                                 runtime=runtime, version=runtimes[runtime]))
    return sorted(rows, key=lambda d: tuple(map(int, d["version"].split("."))), reverse=True)


BUSY_MESSAGE = "Simulator is changing device state. Wait a moment and try again."


def openable_devices(rows):
    """Validate the whole selection before excluding transitional devices."""
    seen = set()
    usable = []
    for row in rows:
        udid = row["id"]
        if not isinstance(udid, str) or not udid or udid != udid.strip() or udid in seen:
            raise host.HostError("Simulator returned missing or duplicate IDs. Refresh the inventory.")
        seen.add(udid)
        if row["state"] in ("Booted", "Shutdown"):
            usable.append(row)
        elif row["state"] not in ("Booting", "Creating", "Shutting Down"):
            raise host.HostError("Simulator returned an unknown device state. Refresh the inventory.")
    return usable


def simctl(directory, *args, timeout=30):
    # Keep xcrun on the developer directory used for selection, even if Xcode changes.
    return host.run("/usr/bin/env", f"DEVELOPER_DIR={directory}",
                    "/usr/bin/xcrun", "simctl", *args, timeout=timeout)


def devices():
    directory = host.developer_dir()
    data = json.loads(simctl(directory, "list", "--json", timeout=300))
    return [dict(row, developer=directory) for row in inventory(data)]


def refresh(device):
    rows = [row for row in devices() if row["id"] == device["id"]]
    if len(rows) != 1 or any(rows[0][k] != device[k] for k in ("developer", "runtime", "type")):
        raise host.HostError("Simulator selection changed. Open the picker again.")
    return rows[0]["state"]


@contextmanager
def exclusive(udid):
    # Only reached on a Mac after discovery. Keep lock files so a new process
    # cannot open a different inode while a previous operation is finishing.
    import fcntl
    directory = Path.home() / "Library" / "Caches" / "OrbitMobile" / "locks"
    directory.mkdir(parents=True, mode=0o700, exist_ok=True)
    filename = hashlib.sha256(udid.encode()).hexdigest()
    with (directory / filename).open("a") as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise host.HostError("Another Orbit operation is active for this device.") from exc
        yield


def choose(rows, *, status_only=False):
    # Pass names as arguments so custom device names remain data.
    prompt = "Select a device for a read-only status check" if status_only else "Open a device in Simulator"
    script = f"""on run labels
        set picked to choose from list labels with title "Orbit Mobile" with prompt "{prompt}"
        if picked is false then return ""
        return item 1 of picked
    end run"""
    labels = [f"{i+1}. {d['name']} · iOS {d['version']} · {d['state']}" for i, d in enumerate(rows)]
    choice = host.run("/usr/bin/osascript", "-e", script, *labels, timeout=600)
    return rows[labels.index(choice)] if choice else None


@dataclass
class Session:
    device: dict
    request: str = field(default_factory=lambda: uuid4().hex[:12])
    owned: bool = False
    state: str = "Unknown"

    def observe(self):
        self.state = refresh(self.device)
        return self.state

    def command(self, action, timeout):
        try:
            simctl(self.device["developer"], action, self.device["id"], timeout=timeout)
        except host.HostError as exc:
            try:
                self.observe()
            except (host.HostError, KeyError, ValueError):
                self.state = "Unknown"
            raise host.HostError(
                f"{action} failed or timed out (request {self.request}). "
                f"Observed state: {self.state}. Check the device before retrying."
            ) from exc

    def boot(self, show=True, *, attach_only=False):
        current = self.observe()
        if attach_only and current != "Booted":
            raise host.HostError("Selected phone is no longer booted. Check the device before retrying.")
        if current == "Shutdown":
            # Separate boot from waiting. An attached device is never ours to clean up.
            self.command("boot", timeout=90)
            self.owned = True
            self.command("bootstatus", timeout=240)
            if self.observe() != "Booted":
                raise host.HostError(f"Boot incomplete. Observed state: {self.state}.")
        elif current != "Booted":
            raise host.HostError(f"Device is {current}. Wait for a stable state.")
        if show:
            directory = self.device["developer"]
            host.run("/usr/bin/open", str(directory / "Applications/Simulator.app"),
                     "--args", "-CurrentDeviceUDID", self.device["id"])

    def shutdown(self, *, explicit=False):
        if not (self.owned or explicit):
            return
        current = self.observe()
        if current == "Booted" or (current == "Booting" and self.owned):
            self.command("shutdown", timeout=90)
            self.observe()
        if self.state != "Shutdown":
            raise host.HostError(f"Shutdown incomplete. Observed state: {self.state}.")
        self.owned = False


@contextmanager
def session(device):
    with exclusive(device["id"]):
        yield Session(device)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", nargs="?", choices=["list", "open", "stop"], default="open")
    parser.add_argument("udid", nargs="?")
    args = parser.parse_args()
    rows = devices()
    if not rows:
        raise host.HostError("Install an iOS runtime in Xcode Settings > Components and create a simulator in Devices and Simulators.")
    if args.action == "list":
        print(json.dumps([{k: v for k, v in row.items() if k != "developer"} for row in rows], indent=2))
        return
    if args.action == "open":
        available = openable_devices(rows)
        requested_busy = (args.udid and any(row["id"] == args.udid for row in rows)
                          and not any(row["id"] == args.udid for row in available))
        if requested_busy or (not args.udid and not available):
            raise host.HostError(BUSY_MESSAGE)
        rows = available
    if args.udid:
        selected = next((d for d in rows if d["id"] == args.udid), None)
        if selected is None:
            raise host.HostError("That device is unavailable. Run list to see installed devices.")
    elif args.action == "stop":
        parser.error("stop requires a device UDID")
    else:
        selected = choose(rows)
    if selected:
        with session(selected) as live:
            if args.action == "stop":
                live.shutdown(explicit=True)
            else:
                live.boot()


if __name__ == "__main__":
    try:
        main()
    except (host.HostError, ValueError, KeyError, OSError) as exc:
        sys.exit(f"Orbit Mobile: {exc}")
