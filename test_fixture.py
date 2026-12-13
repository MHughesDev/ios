from unittest import TestCase
from unittest.mock import patch
from uuid import uuid4
import json

from ci_fixture import IOS, PHONE, exercise, select


class FixtureTests(TestCase):
    def test_endpoints(self):
        def runtime(version):
            return dict(identifier=IOS + version, isAvailable=True, version=version,
                        supportedDeviceTypes=[dict(identifier=PHONE + "16")])
        rows = [runtime(version) for version in ("18.10", "18.9", "18.11", "15.0", "16.0")]
        rows[-1]["isAvailable"] = False
        targets, missing = select(dict(runtimes=rows, devices={}))
        self.assertEqual([target[0] for target in targets], ["18.9", "18.11"])
        self.assertEqual(missing, ["15.0", "16.0"])
        self.assertEqual(len(select(dict(runtimes=rows[:1], devices={}))[0]), 1)

    def run_probe(self, output, mismatch_at=0, xcode_shutdown=False, stopped_after_status=False):
        udid = str(uuid4())
        actions = []
        name = None
        state = "Shutdown"
        runtime, model = IOS + "18", PHONE + "16"
        def sim(directory, action, *args, **kw):
            nonlocal name, state
            actions.append(action)
            if action == "create":
                name = args[0]
                return udid
            if action == "list":
                if xcode_shutdown and actions.count("list") == 4:
                    state = "Shutdown"
                if stopped_after_status and actions.count("list") == 6:
                    state = "Shutdown"
                device = dict(udid=udid, name="other" if actions.count("list") == mismatch_at else name,
                              deviceTypeIdentifier=model, state=state)
                return json.dumps(dict(devices={runtime: [device]}))
            self.assertEqual(args[0], udid)
            if action == "boot":
                state = "Booted"
            if action == "shutdown":
                state = "Shutdown"
            if action == "uninstall":
                self.assertEqual(state, "Booted")
        with patch("ci_fixture.simctl", side_effect=sim), patch("ci_fixture.host.run", return_value=output):
            result = exercise("/fixture", runtime, model)
        return result, actions

    def test_verified(self):
        result, actions = self.run_probe("Test Case OrbitProbeTests.testSaveAndRestart passed")
        self.assertEqual(result, ("verified", "deleted"))
        self.assertIn("uninstall", actions)
        self.assertEqual(actions[-1], "delete")

    def test_uninstall_after_xcode_shutdown(self):
        result, actions = self.run_probe("Test Case OrbitProbeTests.testSaveAndRestart passed",
                                         xcode_shutdown=True)
        self.assertEqual(result, ("verified", "deleted"))
        self.assertEqual(actions.count("boot"), 2)
        self.assertEqual(actions.count("uninstall"), 1)

    def test_zero_tests_is_failure_with_cleanup(self):
        result, actions = self.run_probe("TEST SUCCEEDED")
        self.assertEqual(result, ("failed at assert executed test", "deleted"))
        self.assertNotIn("uninstall", actions)

    def test_identity_mismatch(self):
        for check in range(1, 9):
            result, actions = self.run_probe("Test Case OrbitProbeTests.testSaveAndRestart passed", check)
            self.assertNotIn("delete", actions)
            self.assertNotEqual(result[1], "deleted")

    def test_status_contract_and_cleanup(self):
        from mac.orbit.control import Connection
        request = Connection.request
        seen = []

        def observe(conn, message):
            seen.append(message["op"])
            return request(conn, message)

        with patch.object(Connection, "request", observe):
            result, actions = self.run_probe("Test Case OrbitProbeTests.testSaveAndRestart passed")
        self.assertEqual(seen, ["observe", "observe", "input", "observe"])
        self.assertEqual(result, ("verified", "deleted"))
        self.assertEqual(actions.count("shutdown"), 1)

    def test_unexpected_status_field_fails_with_owned_cleanup(self):
        from mac.orbit.control import Connection
        request = Connection.request

        def extra_field(conn, message):
            reply = request(conn, message)
            if "result" in reply:
                reply["result"]["name"] = "private"
            return reply

        with patch.object(Connection, "request", extra_field):
            result, actions = self.run_probe("Test Case OrbitProbeTests.testSaveAndRestart passed")
        self.assertEqual(result, ("failed at read-only status", "deleted"))
        self.assertEqual(actions[-1], "delete")

    def test_session_close_must_leave_the_phone_booted(self):
        result, actions = self.run_probe("Test Case OrbitProbeTests.testSaveAndRestart passed",
                                         stopped_after_status=True)
        self.assertEqual(result, ("failed at read-only status", "deleted"))
        self.assertNotIn("uninstall", actions)
        self.assertNotIn("shutdown", actions)
