import json
import sys
import tempfile
from pathlib import Path
from unittest import TestCase, mock, skipIf
import simulator as sim


PHONE = dict(id="one", type="iPhone", name="Phone", state="Shutdown",
             developer=Path("/Xcode Beta/Developer"), runtime="iOS-18", version="18.1")
OTHER = dict(PHONE, id="two", runtime="iOS-26", version="26.1")


class Tests(TestCase):
    def test_version_order_and_filtering(self):
        data = {"runtimes": [], "devices": {}}
        for system, v in [("iOS", "18.9"), ("tvOS", "26"), ("iOS", "18.10"), ("iOS", "17")]:
            key = f"com.apple.CoreSimulator.SimRuntime.{system}-{v}"
            data["runtimes"].append(dict(identifier=key, version=v, isAvailable=v!="17"))
            data["devices"][key] = [
                dict(isAvailable=True, udid=key, name="Phone", state="Shutdown",
                     deviceTypeIdentifier="com.apple.CoreSimulator.SimDeviceType.iPhone-15"),
                dict(isAvailable=False), dict(isAvailable=True, deviceTypeIdentifier="Watch")]
        rows = sim.inventory(data)
        self.assertEqual([d["version"] for d in rows], ["18.10", "18.9"])
        self.assertTrue(rows[0]["runtime"].endswith("18.10"))

    @mock.patch.object(sim, "devices", return_value=[OTHER])
    @mock.patch.object(sim, "session")
    def test_missing_id_never_substitutes(self, session, _):
        with mock.patch("sys.argv", ["simulator.py", "open", "one"]):
            self.assertRaises(sim.host.HostError, sim.main)
        session.assert_not_called()

    @mock.patch.object(sim, "devices", return_value=[PHONE])
    @mock.patch.object(sim.host, "run", return_value="")
    @mock.patch.object(sim, "session")
    def test_cancel(self, session, _, __):
        with mock.patch("sys.argv", ["simulator.py"]):
            sim.main()
        session.assert_not_called()

    @mock.patch.object(sim, "devices")
    @mock.patch.object(sim.host, "run")
    def test_stale_selection(self, run, devices):
        for rows in [[OTHER], [PHONE, PHONE], [dict(PHONE, runtime="iOS-17")],
                     [dict(PHONE, developer=Path("/another"))],
                     [dict(PHONE, type="iPad")], [dict(PHONE, state="Shutting Down")]]:
            devices.return_value = rows
            live = sim.Session(PHONE)
            self.assertRaises(sim.host.HostError, live.boot)
            with self.assertRaises(sim.host.HostError):
                live.shutdown(explicit=True)
        run.assert_not_called()

    @mock.patch.object(sim, "devices")
    @mock.patch.object(sim.host, "run")
    def test_boot_and_cleanup_owned_device(self, run, devices):
        running = [OTHER, dict(PHONE, state="Booted")]
        devices.side_effect = [[OTHER, PHONE], running, running, [OTHER, PHONE]]
        live = sim.Session(PHONE)
        live.boot()
        self.assertTrue(live.owned)
        live.shutdown()
        self.assertFalse(live.owned)
        self.assertEqual([c.args[-2:] for c in run.call_args_list], [
            ("boot", "one"), ("bootstatus", "one"),
            ("-CurrentDeviceUDID", "one"), ("shutdown", "one")])
        self.assertIn("DEVELOPER_DIR=/Xcode Beta/Developer", run.call_args_list[0].args)

    @mock.patch.object(sim, "devices", return_value=[dict(PHONE, state="Booted")])
    @mock.patch.object(sim, "simctl")
    def test_attached_not_owned(self, command, _):
        live = sim.Session(PHONE)
        live.boot(show=False)
        live.shutdown()
        command.assert_not_called()

    @mock.patch.object(sim, "devices")
    @mock.patch.object(sim, "simctl", side_effect=sim.host.HostError("timeout"))
    def test_timeout_never_retries(self, command, devices):
        live = sim.Session(PHONE)
        devices.side_effect = [[PHONE], [dict(PHONE, state="Booting")],
                               [dict(PHONE, state="Booted")], [PHONE]]
        with self.assertRaisesRegex(sim.host.HostError, "Observed state: Booting"):
            live.boot()
        self.assertFalse(live.owned)
        with self.assertRaisesRegex(sim.host.HostError, "Observed state: Shutdown"):
            live.shutdown(explicit=True)
        self.assertEqual([c.args[1] for c in command.call_args_list], ["boot", "shutdown"])

    @mock.patch.object(sim, "devices", return_value=[PHONE])
    def test_list_omits_paths(self, _):
        with mock.patch("sys.argv", ["simulator.py", "list"]), mock.patch("builtins.print") as output:
            sim.main()
        self.assertNotIn("developer", json.loads(output.call_args.args[0])[0])

    @skipIf(sys.platform == "win32", "Simulator lock uses macOS file locking")
    def test_exclusive_per_udid(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(Path, "home", return_value=Path(folder)):
            with sim.session(PHONE), sim.session(OTHER):
                with self.assertRaisesRegex(sim.host.HostError, "active"):
                    with sim.session(PHONE):
                        self.fail("Concurrent operation was admitted")
            with sim.session(PHONE):
                pass

    def test_open_picker_excludes_busy_devices_without_substitution(self):
        busy = dict(PHONE, state="Shutting Down")
        with (mock.patch.object(sim, "devices", return_value=[busy, OTHER]),
              mock.patch.object(sim, "choose", return_value=None) as choose,
              mock.patch.object(sim, "session") as session):
            with mock.patch("sys.argv", ["simulator.py", "open"]):
                sim.main()
            choose.assert_called_once_with([OTHER])
            with (mock.patch("sys.argv", ["simulator.py", "open", PHONE["id"]]),
                  self.assertRaisesRegex(sim.host.HostError, "try again")):
                sim.main()
            session.assert_not_called()

    def test_no_picker_for_busy_or_invalid_inventory(self):
        for rows in [[dict(PHONE, state="Booting")], [PHONE, PHONE], [dict(PHONE, id="")]]:
            with (mock.patch.object(sim, "devices", return_value=rows),
                  mock.patch.object(sim, "choose") as choose,
                  mock.patch("sys.argv", ["simulator.py", "open"]),
                  self.assertRaises(sim.host.HostError)):
                sim.main()
            choose.assert_not_called()

    @mock.patch.object(sim, "devices", return_value=[dict(PHONE, state="Booting")])
    @mock.patch.object(sim, "session")
    def test_stop_still_checks_live_state_even_if_busy(self, session, _):
        with mock.patch("sys.argv", ["simulator.py", "stop", PHONE["id"]]):
            sim.main()
        session.return_value.__enter__.return_value.shutdown.assert_called_once_with(explicit=True)
