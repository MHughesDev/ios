"""Pick an installed Simulator device on the local Mac."""
import argparse
import json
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
            if d.get("isAvailable"):
                rows.append(dict(id=d["udid"], name=d["name"], state=d["state"],
                                 type=d.get("deviceTypeIdentifier", ""),
                                 version=runtimes[runtime]))
    return sorted(rows, key=lambda d: tuple(map(int, d["version"].split("."))), reverse=True)


def devices():
    host.developer_dir()
    return inventory(json.loads(host.run("/usr/bin/xcrun", "simctl", "list", "--json", timeout=300)))


def choose(rows):
    # Pass names as arguments so custom device names remain data.
    script = """on run labels
        set picked to choose from list labels with title "Orbit Mobile" with prompt "Open a device in Simulator"
        if picked is false then return ""
        return item 1 of picked
    end run"""
    labels = [f"{i+1}. {d['name']} · iOS {d['version']} · {d['state']}" for i, d in enumerate(rows)]
    choice = host.run("/usr/bin/osascript", "-e", script, *labels, timeout=600)
    return rows[labels.index(choice)] if choice else None


def boot(device, show=True):
    directory = host.developer_dir()
    host.run("/usr/bin/xcrun", "simctl", "bootstatus", device["id"], "-b", timeout=240)
    if show:
        host.run("/usr/bin/open", str(directory / "Applications/Simulator.app"),
                 "--args", "-CurrentDeviceUDID", device["id"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", nargs="?", choices=["list", "open", "stop"], default="open")
    parser.add_argument("udid", nargs="?")
    args = parser.parse_args()
    rows = devices()
    if not rows:
        raise host.HostError("Install an iOS runtime in Xcode Settings > Components and create a simulator in Devices and Simulators.")
    if args.action == "list":
        print(json.dumps(rows, indent=2))
        return
    if args.udid:
        selected = next((d for d in rows if d["id"] == args.udid), None)
        if selected is None:
            raise host.HostError("That device is unavailable. Run list to see installed devices.")
    elif args.action == "stop":
        parser.error("stop requires a device UDID")
    else:
        selected = choose(rows)
    if selected:
        if args.action == "stop":
            host.run("/usr/bin/xcrun", "simctl", "shutdown", selected["id"])
        else:
            boot(selected)


if __name__ == "__main__":
    try:
        main()
    except (host.HostError, ValueError, KeyError) as exc:
        sys.exit(f"Orbit Mobile: {exc}")
