"""Build an owned app on fresh iPhone simulators in disposable GitHub runners."""
import datetime
import json
import os
from pathlib import Path
import platform
import re
import tempfile
import time
from uuid import UUID, uuid4

from mac.orbit.control import Control
from mobile_control import MobileSessions
from simulator import host, simctl

PROJECT = Path("fixture/OrbitProbe.xcodeproj")
PHONE = "com.apple.CoreSimulator.SimDeviceType.iPhone-"
IOS = "com.apple.CoreSimulator.SimRuntime.iOS-"


def select(data):
    """Use runtime-supported models, even if no device has been provisioned yet."""
    candidates = []
    missing = []
    for rt in data["runtimes"]:
        if not rt["identifier"].startswith(IOS):
            continue
        version = rt["version"]
        if not re.fullmatch(r"\d+(\.\d+){0,2}", version):
            continue
        models = [kind["identifier"] for kind in rt.get("supportedDeviceTypes", [])
                  if kind["identifier"].startswith(PHONE)]
        if not models:
            models = [row["deviceTypeIdentifier"] for row in data["devices"].get(rt["identifier"], [])
                      if row.get("isAvailable") and row.get("deviceTypeIdentifier", "").startswith(PHONE)]
        if not rt.get("isAvailable") or int(version.split(".")[0]) < 16 or not models:
            missing.append(version)
            continue
        candidates.append((version, rt["identifier"], models[0]))
    candidates.sort(key=lambda item: tuple(map(int, item[0].split("."))))
    return candidates[:1] + (candidates[-1:] if len(candidates) > 1 else []), missing


class OwnershipError(ValueError):
    """Never act on a device whose identity has changed."""


def verify(directory, runtime, model, name, udid):
    data = json.loads(simctl(directory, "list", "devices", "--json", timeout=90))
    matches = [d for d in data["devices"].get(runtime, []) if d["udid"] == udid]
    if len(matches) != 1 or matches[0]["name"] != name or matches[0]["deviceTypeIdentifier"] != model:
        raise OwnershipError("Fixture ownership mismatch")
    return matches[0]["state"]


def ensure_booted(directory, runtime, model, name, udid):
    state = verify(directory, runtime, model, name, udid)
    if state == "Shutdown":
        simctl(directory, "boot", udid, timeout=120)
    elif state not in ("Booting", "Booted"):
        raise ValueError("Unexpected device transition")
    simctl(directory, "bootstatus", udid, timeout=360)
    state = verify(directory, runtime, model, name, udid)
    if state != "Booted":
        raise ValueError("Simulator did not finish booting")
    return dict(developer=directory, runtime=runtime, type=model, id=udid, state=state)


def check_status(device):
    """Check only this fixture's newly created device, using its verified snapshot."""
    snapshot = time.monotonic(), [device]
    broker = Control()
    sessions = MobileSessions(broker)
    sid = sessions.simulator(device, lambda: snapshot)
    client = broker.connect()

    def expect(ident, operation, **expected):
        reply = client.request({"v": 1, "id": ident, "session": sid, "op": operation, "payload": {}})
        if reply != {"id": ident, **expected}:
            raise ValueError("Incorrect status response")

    try:
        expect("before", "observe", error="denied")
        broker.grant(client, sid, scope={"observe"}, ttl=10)
        expect("status", "observe", result={"kind": "simulator", "state": "Booted"})
        expect("blocked", "input", error="unsupported")
        broker.takeover(sid)
        expect("after", "observe", error="denied")
    finally:
        client.close()
        sessions.stop(sid)


def exercise(directory, runtime, model):
    name = "OrbitProbe-" + uuid4().hex
    phase = "create"
    owned = None
    result = "untested"
    cleanup = "no verified device"
    try:
        udid = simctl(directory, "create", name, model, runtime, timeout=120)
        UUID(udid)
        phase = "ownership"
        if verify(directory, runtime, model, name, udid) != "Shutdown":
            raise ValueError("Unexpected initial state")
        owned = udid
        phase = "boot"
        # Keep ownership of the boot lifecycle. Xcode may restore an initially
        # shut-down destination after completing an otherwise passing UI test.
        ensure_booted(directory, runtime, model, name, udid)
        with tempfile.TemporaryDirectory() as folder:
            phase = "build, install and UI test"
            output = host.run("/usr/bin/env", f"DEVELOPER_DIR={directory}", "/usr/bin/xcodebuild",
                              "test", "-project", str(PROJECT), "-scheme", "OrbitProbe",
                              "-derivedDataPath", folder, "-destination", f"platform=iOS Simulator,id={udid}",
                              "-parallel-testing-enabled", "NO", "-maximum-concurrent-test-simulator-destinations", "1",
                              "-only-testing:OrbitProbeTests/OrbitProbeTests/testSaveAndRestart",
                              timeout=540)
            phase = "assert executed test"
            if not re.search(r"Test Case .*testSaveAndRestart.* passed", output):
                raise ValueError("Missing passing case")
        phase = "post-test boot"
        device = ensure_booted(directory, runtime, model, name, owned)
        phase = "read-only status"
        check_status(device)
        if verify(directory, runtime, model, name, owned) != "Booted":
            raise ValueError("Fixture no longer booted")
        phase = "uninstall"
        simctl(directory, "uninstall", udid, "org.orbitmobile.probe", timeout=90)
        result = "verified"
    except OwnershipError:
        owned = None
        result = f"failed at {phase}"
    except Exception:
        result = f"failed at {phase}"
    finally:
        if owned:
            try:
                if verify(directory, runtime, model, name, owned) != "Shutdown":
                    simctl(directory, "shutdown", owned, timeout=90)
                if verify(directory, runtime, model, name, owned) != "Shutdown":
                    raise ValueError("Device still active")
                simctl(directory, "delete", owned, timeout=90)
                cleanup = "deleted"
            except Exception:
                cleanup = "cleanup failed"
    return result, cleanup


def check():
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("ORBIT_RUNNER") != "github-hosted":
        raise SystemExit("Only run in disposable GitHub-hosted CI.")
    directory = host.developer_dir()
    data = json.loads(simctl(directory, "list", "--json", timeout=300))
    targets, missing = select(data)
    version = host.run("/usr/bin/xcodebuild", "-version").replace("\n", " ")
    sdk = host.run("/usr/bin/xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
    sha = os.environ["GITHUB_SHA"]
    lines = [
        "## OrbitProbe · Simulator application evidence", "",
        f"{datetime.date.today()} · {sha} · macOS {platform.mac_ver()[0]} {platform.machine()} · {version} · SDK {sdk}",
        "", "Install, launch, type, save, terminate, relaunch, read, check status grants and takeover, uninstall and remove the disposable simulator.",
        "", "| iOS | Model | Application | Cleanup |", "| --- | --- | --- | --- |",
    ]
    passed = bool(targets)
    for version, runtime, model in targets:
        result, cleanup = exercise(directory, runtime, model)
        lines.append(f"| {version} | {model.split('.')[-1]} | {result} | {cleanup} |")
        print(f"::notice::iOS {version} {model.split('.')[-1]} {result}, cleanup {cleanup}", flush=True)
        passed &= result == "verified" and cleanup == "deleted"
    if len(targets) < 2:
        lines.append("\nFewer than two eligible iOS runtimes. Cross-version coverage is untested.")
    if missing:
        lines.append("\nUnavailable or ineligible versions (untested): " + ", ".join(missing))
    lines.append("\nAll unlisted configurations, physical devices and third-party software are untested.")
    text = "\n".join(lines)
    print(text)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
        print(text, file=summary)
    if not passed:
        raise SystemExit("Owned fixture verification incomplete")


if __name__ == "__main__":
    try:
        check()
    except Exception:
        raise SystemExit("Fixture inventory or reporting failed") from None
