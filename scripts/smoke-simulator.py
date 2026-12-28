#!/usr/bin/env python3
"""Opt-in live simulator check. All device changes are in fresh private sets."""
import argparse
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


def exchange(port, token):
    # The handshake DeviceLab uses, without logging requests, replies or credentials.
    with socket.create_connection(("127.0.0.1", port), timeout=30) as conn, conn.makefile("rb") as lines:
        params = {"protocol": PROTOCOL, "client": {"name": "devicelab", "version": "1"}, "token": token}
        for i, (method, body) in enumerate([("hello", params), ("list", {})], 1):
            request = {"id": i, "method": method, "params": body}
            conn.sendall(json.dumps(request).encode() + b"\n")
            reply = json.loads(lines.readline(2**20))
            if reply.get("id") != i or not isinstance(reply.get("result"), dict):
                raise RuntimeError(f"Headless {method} failed")
            result = reply["result"]
            if method == "hello":
                images = result.get("images")
                if not images or any(x["os"]["family"] != "ios" for x in images):
                    raise RuntimeError("Missing iOS images in hello")
            elif result.get("devices") != []:
                raise RuntimeError("Expected an empty private device list")


def check_cli(command, data):
    token = secrets.token_urlsafe(32)
    proc = subprocess.Popen(
        [command, "--headless", "--data-dir", data], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        env={**os.environ, "DEVICELAB_EMU_TOKEN": token},
    )
    try:
        if not select.select([proc.stdout], [], [], 90)[0]:
            raise TimeoutError("No ready line")
        ready = json.loads(proc.stdout.readline(4096))
        if ready.get("host") != "127.0.0.1" or ready.get("protocol") != PROTOCOL:
            raise RuntimeError("Bad ready line")
        for _ in range(2):
            exchange(ready["port"], token)
        proc.stdin.close()
        if proc.wait(timeout=30) != 0:
            raise RuntimeError("Headless shutdown failed")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        proc.stdin.close()
        proc.stdout.close()
    print("LIVE_SIMULATOR_CLI_OK", flush=True)


def exercise(root, runner):
    env = dict(os.environ, IOS_EMULATOR_SMOKE_ROOT=str(root))
    env.pop("IOS_EMULATOR_SMOKE_RUNNER", None)
    if runner:
        env["IOS_EMULATOR_SMOKE_RUNNER"] = str(runner)
    tests = subprocess.Popen(
        ["swift", "test", "--package-path", "Core", "--filter", "LiveSimulatorTests"],
        env=env, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, start_new_session=True,
    )
    try:
        output, _ = tests.communicate(timeout=1200 if runner else 720)
    except BaseException:
        if tests.poll() is None:
            os.killpg(tests.pid, signal.SIGKILL)
        tests.wait()
        raise
    print(output, flush=True)
    if tests.returncode or "LIVE_SIMULATOR_TAP_OK" not in output or (runner and "LIVE_SIMULATOR_RUNNER_OK" not in output):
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
        device_set = root / "standalone/DeviceSet"
        catalog = root / "catalog"
        catalog.mkdir()
        runtimes = json.loads(run("xcrun", "simctl", "--set", catalog, "list", "-j", "runtimes"))
        if not any(x.get("isAvailable") and ".iOS-" in x["identifier"] for x in runtimes["runtimes"]):
            print("SKIP: no available iOS Simulator runtime")
            return 77
        run("swift", "build", "--package-path", "Core", "--product", "ios-emulator", timeout=300)
        binaries = Path(run("swift", "build", "--package-path", "Core", "--show-bin-path"))
        check_cli(binaries / "ios-emulator", root / "headless")
        fixture(root)
        try:
            exercise(root, runner)
        finally:
            if device_set.is_dir():
                # The parent created the random root. Never issue default-set cleanup commands.
                simctl = ["xcrun", "simctl", "--set", device_set]
                devices = json.loads(run(*simctl, "list", "-j", "devices"))["devices"]
                for group in devices.values():
                    for device in group:
                        if device["state"] != "Shutdown":
                            run(*simctl, "shutdown", device["udid"], timeout=120)
                        run(*simctl, "delete", device["udid"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
