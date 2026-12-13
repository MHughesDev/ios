import io
import json
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, mock

import readiness
from mac.orbit import host

RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-18-4"
DEVICE = dict(deviceTypeIdentifier="com.apple.CoreSimulator.SimDeviceType.iPhone-16",
              name="Private phone", state="Shutdown", udid="private-id", isAvailable=True)
XCODE = "Xcode 16.3\nBuild version 16E140"


class ReadinessTests(TestCase):
    def test_missing_dependency_before_import(self):
        with TemporaryDirectory() as directory:
            script = Path(directory) / "readiness.py"
            script.write_bytes(Path(readiness.__file__).read_bytes())
            result = subprocess.run([sys.executable, "-I", str(script)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr, "")
        self.assertIn("missing_dependency", result.stdout)
        self.assertIn(readiness.BROWSER, result.stdout)

    def check(self, state, devices=(), available=True, output=XCODE, system="Darwin", error=None):
        payload = json.dumps({
            "runtimes": [{"identifier": RUNTIME, "version": "18.4", "isAvailable": available}],
            "devices": {RUNTIME: devices},
        })
        directory = Path("/Users/private/Xcode.app/Contents/Developer")
        with (mock.patch.object(readiness.platform, "system", return_value=system),
              mock.patch.object(host, "developer_dir", return_value=directory),
              mock.patch.object(host, "run", side_effect=[output, error or payload]) as run,
              mock.patch("sys.stdout", new_callable=io.StringIO) as stream):
            code = readiness.main()
        text = stream.getvalue()
        self.assertTrue(text.startswith(state + ":"), text)
        self.assertNotIn("private", text.lower())
        self.assertEqual(readiness.BROWSER in text, state != "ready")
        self.assertEqual(code, int(state != "ready"))
        if system != "Darwin":
            run.assert_not_called()
        if state == "devices_busy":
            self.assertIn("try again", text)
        if state == "ready":
            self.assertIn("Xcode 16.3 (build 16E140)", text)
            self.assertIn("Available devices: 1", text)
            self.assertEqual(run.call_args_list, [
                mock.call(str(directory / "usr/bin/xcodebuild"), "-version"),
                mock.call(str(directory / "usr/bin/simctl"), "list", "--json", timeout=300)
            ])

    def test_host_and_xcode(self):
        self.check("unsupported_host", system="Windows")
        self.check("missing_xcode", output=host.HostError("private"))
        self.check("probe_failed", output="private")

    def test_runtime_and_devices(self):
        self.check("missing_runtime", [DEVICE], available=False)
        self.check("no_devices")
        self.check("no_devices", [dict(DEVICE, isAvailable=False)])
        self.check("no_devices", [dict(DEVICE, deviceTypeIdentifier="other")])
        self.check("ready", [DEVICE])

    def test_inventory_errors_are_redacted(self):
        self.check("probe_failed", error=host.HostError("private"))
        self.check("probe_failed", error="private")
        self.check("probe_failed", error="{}")

    def test_transitions_and_malformed_inventory(self):
        for state in ("Creating", "Booting", "Shutting Down"):
            with self.subTest(state=state):
                busy = dict(DEVICE, state=state)
                self.check("devices_busy", [busy])
                self.check("ready", [busy, dict(DEVICE, udid="second", state="Booted")])
        for bad in (dict(DEVICE, udid="  "), dict(DEVICE, udid=None),
                    dict(DEVICE, state="private"), dict(DEVICE, state=None)):
            self.check("probe_failed", [bad])
        self.check("probe_failed", [DEVICE, dict(DEVICE, state="Booting")])
