#!/usr/bin/env python3
"""Opt-in live simulator check. All device changes are in fresh private sets."""
import argparse
import http.client
import json
import os
from pathlib import Path
import platform
import plistlib
import secrets
import select
import signal
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
PROTOCOL = "devicelab-emu/1"
GUEST = "devicelab-guest/1"


def run(*args, timeout=90):
    return subprocess.check_output(args, text=True, cwd=ROOT, timeout=timeout).strip()


def fixture(root):
    app = root / "TapProbe.app"
    app.mkdir()
    info = {
        "CFBundleExecutable": "TapProbe", "CFBundleIdentifier": "org.devicelab.smoke.tap",
        "CFBundleName": "TapProbe", "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
        "DTPlatformName": "iphonesimulator", "MinimumOSVersion": "15.0", "UIDeviceFamily": [1, 2],
        "LSRequiresIPhoneOS": True, "UILaunchScreen": {},
    }
    (app / "Info.plist").write_bytes(plistlib.dumps(info))
    run("xcrun", "--sdk", "iphonesimulator", "clang", "-fobjc-arc",
        "-target", f"{platform.machine()}-apple-ios15.0-simulator", "-framework", "UIKit",
        "-framework", "Foundation", ROOT / "scripts/smoke/TapProbe.m", "-o", app / "TapProbe")
    run("/usr/bin/codesign", "--sign", "-", app)


def verify_guest(bridge, token, version):
    # A quarantined runner can still have a running simulator and a bridge.
    # Check actual guest traffic over fresh connections through that bridge.
    if bridge.get("transport") != "http" or bridge.get("host") != "127.0.0.1":
        raise RuntimeError("Expected a loopback HTTP guest bridge")

    class BridgeUnavailable(RuntimeError):
        pass

    def request(method, params, bearer=token, timeout=30):
        http_client = http.client.HTTPConnection("127.0.0.1", bridge["port"], timeout=timeout)
        headers = {"Content-Type": "application/json"}
        if bearer is not None:
            headers["Authorization"] = "Bearer " + bearer
        body = json.dumps({"id": 1, "method": method, "params": params})
        try:
            http_client.request("POST", "/rpc", body, headers)
            reply = http_client.getresponse()
            if bearer != token:
                if reply.status != 401:
                    raise RuntimeError("Guest did not require authentication")
                return
            data = json.loads(reply.read(2**20))
            if (reply.status != 200 or type(data.get("id")) is not int or data["id"] != 1
                    or "error" in data or not isinstance(data.get("result"), dict)):
                raise RuntimeError(f"Guest {method} failed")
            return data["result"]
        except (ConnectionError, TimeoutError):
            raise BridgeUnavailable(f"Guest {method} unavailable over the private bridge") from None
        except (OSError, http.client.HTTPException, ValueError):
            raise RuntimeError(f"Guest {method} unavailable over the private bridge") from None
        finally:
            http_client.close()

    # The bridge closes fresh connections while XCTest starts. Wait for the first
    # HTTP response. A status other than 401 fails immediately, even on cold boot.
    deadline = time.monotonic() + 120
    waiting = False
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise RuntimeError("No guest HTTP response through the private bridge within 120 seconds")
        try:
            request("health", {}, bearer=None, timeout=min(remaining, 5))
            break
        except BridgeUnavailable:
            if not waiting:
                print("Waiting for the private XCTest runner to accept HTTP connections.", flush=True)
                waiting = True
            time.sleep(max(0, min(2, deadline - time.monotonic())))
    request("health", {}, bearer=secrets.token_urlsafe(24))
    hello = request("hello", {"protocol": GUEST})
    guest, system, methods = hello.get("guest"), hello.get("os"), hello.get("capabilities")
    if (hello.get("protocol") != GUEST or not isinstance(system, dict) or system.get("family") != "ios"
            or not isinstance(system.get("version"), str) or not isinstance(guest, dict)
            or guest.get("name") != "devicelab-ios-runner" or not isinstance(guest.get("version"), str)
            or guest["version"] != version or not isinstance(methods, list)
            or not all(isinstance(name, str) for name in methods)):
        raise RuntimeError("Unexpected runner hello")
    if request("health", {}).get("ok") is not True:
        raise RuntimeError("Guest health check failed")


def runner_lifecycle(call, catalog, version, sdk=None):
    device = {"device": "runner-smoke"}
    token = secrets.token_urlsafe(32)
    ready = [x for x in catalog["images"] if x.get("ready")]
    if not ready:
        raise RuntimeError("No ready iOS simulator image")
    match = next((x for x in ready if sdk and x["os"].get("version") == sdk), None)
    if match:
        print("Using the installed iOS runtime matching the runner SDK.", flush=True)
    else:
        print("No matching runner SDK runtime. Falling back to the first ready iOS image.", flush=True)
    image = (match or ready[0])["id"]
    model = next(x["id"] for x in catalog["models"] if x["kind"] == "phone")
    spec = {"model": model, "image": image, "cpus": 2, "memory_mb": 2048, "disk_gb": 16}

    def wait_for(state, timeout):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            records = call("list")["devices"]
            if len(records) != 1 or records[0]["id"] != device["device"]:
                raise RuntimeError("Unexpected private device list")
            if records[0]["state"] == state:
                return
            if records[0]["state"] == "error":
                raise RuntimeError(f"Device failed while waiting for {state}")
            time.sleep(1)
        raise TimeoutError(f"Device never reached {state}")

    call("create", {**device, "spec": spec, "guest_token": token})
    wait_for("stopped", 120)
    if call("start", device).get("state") != "starting":
        raise RuntimeError("Expected asynchronous start")
    wait_for("running", 600)
    if call("health", device).get("ok") is not True:
        raise RuntimeError("Headless simulator has no readable screen")
    screen = call("screen", {**device, "kind": "frames"})
    if screen.get("kind") != "frames" or not screen.get("token") or "jpeg" not in screen["encodings"]:
        raise RuntimeError("Headless frames endpoint unavailable")
    print("LIVE_SIMULATOR_HEADLESS_BOOT_OK", flush=True)
    verify_guest(call("guest_connect", device), token, version)
    call("stop", device)
    wait_for("stopped", 120)
    call("delete", device)
    if call("list").get("devices") != []:
        raise RuntimeError("Private runner device was not deleted")
    print("LIVE_SIMULATOR_RUNNER_OK", flush=True)


def exchange(port, token, version=None, sdk=None):
    # DeviceLab's line protocol interleaves lifecycle events and replies.
    with socket.create_connection(("127.0.0.1", port), timeout=45) as conn, conn.makefile("rb") as lines:
        counter = 0

        def call(method, params=None):
            nonlocal counter
            counter += 1
            request = {"id": counter, "method": method, "params": params or {}}
            conn.sendall(json.dumps(request).encode() + b"\n")
            # Create/delete can be synchronous while a private device set is cold.
            budget = 180 if method in ("hello", "create", "delete") else 45
            deadline = time.monotonic() + budget
            while time.monotonic() < deadline:
                conn.settimeout(max(0.1, deadline - time.monotonic()))
                reply = json.loads(lines.readline(2**22 + 1))
                if "event" in reply:
                    continue
                if reply.get("id") != counter or not isinstance(reply.get("result"), dict):
                    raise RuntimeError(f"Headless {method} failed")
                return reply["result"]
            raise TimeoutError(f"No response to {method}")

        catalog = call("hello", {"protocol": PROTOCOL, "client": {"name": "devicelab", "version": "1"}, "token": token})
        images = catalog.get("images")
        if not images or any(x["os"]["family"] != "ios" for x in images):
            raise RuntimeError("Missing iOS images in hello")
        if call("list").get("devices") != []:
            raise RuntimeError("Expected an empty private device list")
        if version is not None:
            runner_lifecycle(call, catalog, version, sdk)


def diagnose_runner(data):
    # The public protocol reports a usable screen as running even when automation
    # is quarantined. Never copy arbitrary process output or credentials to CI.
    for path in (data / "Devices").glob("*.json"):
        try:
            record = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        reason = (record.get("lastError") or "").lower()
        if "unable to find a device" in reason or "destination specifier" in reason:
            message = "Xcode could not resolve the simulator in the private set."
        elif "invalid option" in reason or "unknown option" in reason:
            message = "Xcode rejected a runner command-line option."
        elif "xcodebuild exited" in reason:
            message = "The private xcodebuild session exited before an authenticated hello."
        elif "the runner listener started" in reason:
            message = "The runner reported ready but the authenticated hello did not complete."
        elif "xctest started the runner test" in reason:
            message = "XCTest started the runner test but it did not report listener readiness."
        elif "waiting for xcode to start" in reason:
            message = "Xcode had not reported starting the runner test by the readiness deadline."
        elif record.get("state") == "quarantined":
            message = "The simulator booted but the runner did not answer in time."
        else:
            continue
        print(message, file=sys.stderr, flush=True)


def check_cli(command, data, runner=None):
    token = secrets.token_urlsafe(32)
    env = dict(os.environ, DEVICELAB_EMU_TOKEN=token)
    version = sdk = None
    if runner:
        env["IOS_EMULATOR_RUNNER"] = str(runner)
        manifest = json.loads((runner / "manifest.json").read_text())
        version, sdk = manifest["version"], manifest.get("sdk")
        if not isinstance(version, str) or not version:
            raise ValueError("Missing runner version")
    proc = subprocess.Popen(
        [command, "--headless", "--data-dir", data], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        env=env, start_new_session=True,
    )
    try:
        if not select.select([proc.stdout], [], [], 90)[0]:
            raise TimeoutError("No ready line")
        ready = json.loads(proc.stdout.readline(4096))
        if ready.get("host") != "127.0.0.1" or ready.get("protocol") != PROTOCOL:
            raise RuntimeError("Bad ready line")
        exchange(ready["port"], token, version, sdk)
        exchange(ready["port"], token)
    except Exception:
        if runner:
            diagnose_runner(data)
        raise
    finally:
        # EOF lets the emulator stop a partially started device and its xcodebuild session.
        proc.stdin.close()
        proc.stdout.close()
        try:
            proc.wait(timeout=45)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()
            raise
    if proc.returncode != 0:
        raise RuntimeError("Headless shutdown failed")
    print("LIVE_SIMULATOR_CLI_OK", flush=True)


def exercise(root):
    env = dict(os.environ, IOS_EMULATOR_SMOKE_ROOT=str(root))
    tests = subprocess.Popen(
        ["swift", "test", "--package-path", "Core", "--filter", "LiveSimulatorTests"],
        env=env, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, start_new_session=True,
    )
    try:
        output, _ = tests.communicate(timeout=720)
    except BaseException:
        if tests.poll() is None:
            os.killpg(tests.pid, signal.SIGKILL)
        tests.wait()
        raise
    print(output, flush=True)
    if tests.returncode or "LIVE_SIMULATOR_TAP_OK" not in output:
        raise RuntimeError("Live simulator XCTest failed or did not run")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runner", type=Path, help="also require an unpacked trusted XCUITest runner")
    args = parser.parse_args()
    if sys.platform != "darwin":
        print("SKIP: needs macOS with Xcode and an iOS Simulator runtime")
        return 77
    runner = args.runner.resolve(strict=True) if args.runner else None
    if runner and not (runner / "manifest.json").is_file():
        raise ValueError("Expected the unpacked runner directory")
    with tempfile.TemporaryDirectory(prefix="ios-live-") as tmp:
        root = Path(tmp).resolve()
        catalog = root / "catalog"
        catalog.mkdir()
        runtimes = json.loads(run("xcrun", "simctl", "--set", catalog, "list", "-j", "runtimes"))
        if not any(x.get("isAvailable") and ".iOS-" in x["identifier"] for x in runtimes["runtimes"]):
            print("SKIP: no available iOS Simulator runtime")
            return 77
        run("swift", "build", "--package-path", "Core", "--product", "ios-emulator", timeout=300)
        binaries = Path(run("swift", "build", "--package-path", "Core", "--show-bin-path"))
        fixture(root)
        def cleanup(device_set):
            if not device_set.is_dir():
                return
            # The parent created the random root. Never issue default-set cleanup commands.
            simctl = ["xcrun", "simctl", "--set", device_set]
            devices = json.loads(run(*simctl, "list", "-j", "devices"))["devices"]
            for group in devices.values():
                for device in group:
                    if device["state"] != "Shutdown":
                        run(*simctl, "shutdown", device["udid"], timeout=120)
                    run(*simctl, "delete", device["udid"])

        # Exercise both independent paths on this runner even if the first
        # assertion fails. Preserve the exception so either failure fails CI.
        try:
            try:
                exercise(root)
            finally:
                cleanup(root / "standalone/DeviceSet")
        finally:
            try:
                check_cli(binaries / "ios-emulator", root / "headless", runner)
            finally:
                cleanup(root / "headless/DeviceSet")
    return 0


if __name__ == "__main__":
    sys.exit(main())
