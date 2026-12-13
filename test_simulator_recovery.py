"""Exercise discovery and cleanup against a stateful, local-only fake Xcode."""
import json
from pathlib import Path
import sys
import tempfile
from unittest import TestCase, mock, skipIf

import ci_simulator as ci
import simulator as sim


class RecoveryTests(TestCase):
    def setUp(self):
        self.runtime = "com.apple.CoreSimulator.SimRuntime.iOS-18-1"
        self.model = "com.apple.CoreSimulator.SimDeviceType.iPhone-15"
        self.states = {"existing": "Booted", "target": "Shutdown"}
        self.commands = []
        self.timeout = False
        self.enterContext(mock.patch.object(sim.host, "developer_dir", return_value=Path("/Fixture")))
        self.enterContext(mock.patch.object(sim.host, "run", side_effect=self.run_command))

    def run_command(self, *args, timeout):
        self.assertEqual(args[:4], ("/usr/bin/env", "DEVELOPER_DIR=/Fixture", "/usr/bin/xcrun", "simctl"))
        action, udid, *rest = args[4:]
        if action == "list":
            rows = [dict(udid=key, name="Same name", state=value, isAvailable=True,
                         deviceTypeIdentifier=self.model) for key, value in self.states.items()]
            runtime = dict(identifier=self.runtime, version=".".join(self.runtime.split("-")[-2:]), isAvailable=True)
            return json.dumps(dict(runtimes=[runtime], devices={self.runtime: rows}))
        self.commands.append((action, udid))
        self.assertEqual(udid, "target")
        if action == "bootstatus" and self.timeout:
            raise sim.host.HostError("timeout")
        if action == "io":
            self.assertEqual(rest[0], "screenshot")
            raise sim.host.HostError("frame unavailable")
        self.states[udid] = {"boot": "Booting", "bootstatus": "Booted", "shutdown": "Shutdown"}[action]

    def target(self):
        return sim.Session(next(row for row in sim.devices() if row["id"] == "target"))

    def test_reattach_does_not_inherit_cleanup(self):
        owner = self.target()
        owner.boot(show=False)
        attached = self.target()
        attached.boot(show=False)
        attached.shutdown()
        self.assertEqual(self.states["target"], "Booted")
        owner.shutdown()
        self.assertEqual(self.states, {"existing": "Booted", "target": "Shutdown"})
        self.assertEqual(self.commands, [(cmd, "target") for cmd in ("boot", "bootstatus", "shutdown")])

    def test_attach_only_does_not_restart_lost_phone(self):
        client = self.target()
        with self.assertRaisesRegex(sim.host.HostError, "no longer booted"):
            client.boot(show=False, attach_only=True)
        client.shutdown()
        self.assertFalse(client.owned)
        self.assertEqual(self.commands, [])

    def test_bootstatus_timeout_allows_owned_cleanup(self):
        owner = self.target()
        self.timeout = True
        with self.assertRaisesRegex(sim.host.HostError, "Observed state: Booting"):
            owner.boot(show=False)
        owner.shutdown()
        self.assertEqual(self.states["target"], "Shutdown")
        self.assertEqual(self.commands, [(cmd, "target") for cmd in ("boot", "bootstatus", "shutdown")])

    def test_changed_runtime_blocks_owned_cleanup(self):
        owner = self.target()
        owner.boot(show=False)
        self.runtime = "com.apple.CoreSimulator.SimRuntime.iOS-18-2"
        with self.assertRaisesRegex(sim.host.HostError, "selection changed"):
            owner.shutdown()
        self.assertEqual(self.states["target"], "Booted")
        self.assertEqual(self.commands, [("boot", "target"), ("bootstatus", "target")])

    @skipIf(sys.platform == "win32", "CI runner uses macOS file locking")
    def test_ci_failed_capture_still_cleans_up_only_owned_phone(self):
        folder = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(mock.patch.object(Path, "home", return_value=Path(folder)))
        self.enterContext(mock.patch.object(ci.time, "sleep"))
        with self.assertRaisesRegex(SystemExit, "^::error::Simulator check failed during screen capture$"):
            ci.check()
        self.assertIn(("io", "target"), self.commands)
        self.assertEqual(self.commands[-1], ("shutdown", "target"))
        self.assertEqual(self.states, {"existing": "Booted", "target": "Shutdown"})

    @skipIf(sys.platform == "win32", "CI runner uses macOS file locking")
    def test_ci_reconnects_without_duplicate_boot_or_identity_output(self):
        folder = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(mock.patch.object(Path, "home", return_value=Path(folder)))
        output = self.enterContext(mock.patch("builtins.print"))
        with mock.patch.object(ci, "capture") as capture:
            ci.check()
        self.assertEqual([call.args[0]["id"] for call in capture.call_args_list], ["target", "target"])
        self.assertEqual(self.commands, [(cmd, "target") for cmd in ("boot", "bootstatus", "shutdown")])
        lines = "\n".join(call.args[0] for call in output.call_args_list)
        self.assertIn("iPhone-15, iOS 18.1", lines)
        self.assertIn("Existing devices still running: 1", lines)
        self.assertIn("Client cleanup left harness phone booted", lines)
        for private in ("Same name", "target", "/Fixture"):
            self.assertNotIn(private, lines)

    def test_invalid_model_never_reaches_ci_output(self):
        self.model = "com.apple.CoreSimulator.SimDeviceType.iPhone-secret path"
        with mock.patch("builtins.print") as output, self.assertRaisesRegex(SystemExit, "selection"):
            ci.check()
        self.assertNotIn("secret", str(output.call_args_list))
        self.assertEqual(self.commands, [])
