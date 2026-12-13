"""Read-only Simulator readiness. Never expose raw host output to the CLI."""
import json
import platform
import re
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Report:
    state: str
    message: str


BROWSER = ("Browser option: extract orbit-mobile from GitHub Actions. In the folder containing "
           "index.html, run python -m http.server 8081 --bind 127.0.0.1 and open "
           "http://127.0.0.1:8081/ in the same browser profile to keep local work.")


def diagnose():
    if not (Path(__file__).parent / "mac/orbit/host.py").is_file():
        return Report("missing_dependency", "Use a recursive Git checkout and run git submodule update --init.")
    if platform.system() != "Darwin":
        return Report("unsupported_host", "Apple Simulator requires a Mac with Xcode.")

    from mac.orbit import host
    from simulator import BUSY_MESSAGE, inventory, openable_devices

    try:
        developer = host.developer_dir()
        # Use version and build rather than a potentially private installation path.
        output = host.run(str(developer / "usr/bin/xcodebuild"), "-version")
    except (host.HostError, IndexError):
        return Report("missing_xcode", "Select full Xcode in Settings > Locations and finish first launch.")
    match = re.fullmatch(r"Xcode ([0-9.]+)\s+Build version ([A-Za-z0-9]+)", output.strip())
    if not match:
        return Report("probe_failed", "Could not verify the selected Xcode. Check Xcode Settings > Locations.")
    try:
        data = json.loads(host.run(str(developer / "usr/bin/simctl"), "list", "--json", timeout=300))
        if not isinstance(data["runtimes"], list) or not isinstance(data["devices"], dict):
            raise ValueError("Unexpected inventory")
        if not any(rt.get("isAvailable") and rt["identifier"].startswith(
                "com.apple.CoreSimulator.SimRuntime.iOS-") for rt in data["runtimes"]):
            return Report("missing_runtime", "Install an iOS Simulator runtime in Xcode Settings > Components.")
        rows = [row for row in inventory(data)
                if row["type"].startswith(("com.apple.CoreSimulator.SimDeviceType.iPhone-",
                                           "com.apple.CoreSimulator.SimDeviceType.iPad-"))]
        available = openable_devices(rows)
    except (host.HostError, KeyError, ValueError, TypeError, AttributeError):
        return Report("probe_failed", "Could not read Simulator inventory. Open Xcode and retry.")
    if not rows:
        return Report("no_devices", "Create an iPhone or iPad in Xcode > Window > Devices and Simulators.")
    if not available:
        return Report("devices_busy", BUSY_MESSAGE)
    return Report("ready", f"Xcode {match[1]} (build {match[2]}). Available devices: {len(available)}. "
                  "Run python3 simulator.py to choose one.")


def main():
    result = diagnose()
    print(f"{result.state}: {result.message}")
    if result.state != "ready":
        print(BROWSER)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
