from pathlib import Path
from unittest import TestCase, mock
import simulator as sim


class Tests(TestCase):
    def test_version_order_and_filtering(self):
        data = {"runtimes": [], "devices": {}}
        for system, v in [("iOS", "18.9"), ("tvOS", "26"), ("iOS", "18.10"), ("iOS", "17")]:
            key = f"com.apple.CoreSimulator.SimRuntime.{system}-{v}"
            data["runtimes"].append(dict(identifier=key, version=v, isAvailable=v!="17"))
            data["devices"][key] = [dict(isAvailable=True, udid=key, name="Phone", state="Shutdown"),
                                    dict(isAvailable=False)]
        self.assertEqual([d["version"] for d in sim.inventory(data)], ["18.10", "18.9"])

    @mock.patch.object(sim.host, "run")
    @mock.patch.object(sim.host, "developer_dir", return_value=Path("/Xcode/Developer"))
    def test_boot_exact_device(self, _, run):
        sim.boot({"id": "abc"})
        self.assertEqual(run.call_args_list[0].args[-2:], ("abc", "-b"))
        self.assertEqual(run.call_args.args[-1], "abc")

    @mock.patch.object(sim, "devices", return_value=[{"id":"one"}])
    @mock.patch.object(sim, "boot")
    def test_missing_id_never_substitutes(self, boot, _):
        with mock.patch("sys.argv", ["simulator.py", "open", "two"]):
            self.assertRaises(sim.host.HostError, sim.main)
        boot.assert_not_called()
