from unittest import TestCase

from mac.orbit.control import Control
from mobile_control import MobileSessions


class MobileControlTests(TestCase):
    def setUp(self):
        self.now = 10
        self.broker = Control(clock=lambda: self.now)
        self.sessions = MobileSessions(self.broker, clock=lambda: self.now)
        self.a = self.broker.connect()
        self.b = self.broker.connect()
        self.target = dict(id="one", name="Private phone", developer="/local",
                           runtime="iOS-18", type="iPhone", state="Booted")
        self.other = dict(self.target, id="two", state="Shutdown")
        self.rows = [self.other, dict(self.target)]
        self.view = dict(family="mobile", index=0, active=None,
                         workspaces=[dict(id="a", name="Private notes"), dict(id="b")])
        self.phone = self.sessions.simulator(self.target, lambda: (10, self.rows))
        self.browser = self.sessions.browser("a", lambda: (10, self.view))
        self.counter = 0
        self.grant()

    def grant(self):
        self.broker.grant(self.a, self.phone, scope={"observe"}, ttl=30)
        self.broker.grant(self.b, self.browser, scope={"observe"}, ttl=30)

    def request(self, conn, sid, op="observe"):
        self.counter += 1
        return conn.request({"v": 1, "id": str(self.counter), "session": sid,
                             "op": op, "payload": {}})

    def test_minimal_observations_and_no_input(self):
        self.target["id"] = "two"  # Caller cannot redirect a captured identity.
        self.assertEqual(self.request(self.a, self.phone)["result"],
                         {"kind": "simulator", "state": "Booted"})
        self.assertEqual(self.request(self.b, self.browser)["result"],
                         {"kind": "browser", "view": "home"})
        for conn, sid in ((self.a, self.phone), (self.b, self.browser)):
            self.assertEqual(self.request(conn, sid, "describe")["result"]["capabilities"], ["observe"])
            self.assertEqual(self.request(conn, sid, "input")["error"], "unsupported")
        self.assertEqual(self.request(self.a, self.browser)["error"], "denied")
        self.assertEqual(self.request(self.b, self.phone)["error"], "denied")

    def test_takeover_revoke_stop_isolation(self):
        self.broker.takeover(self.phone)
        self.assertEqual(self.request(self.a, self.phone)["error"], "denied")
        self.assertIn("result", self.request(self.b, self.browser))
        self.broker.release(self.phone)
        self.assertEqual(self.request(self.a, self.phone)["error"], "denied")
        self.grant()
        self.broker.revoke(self.browser)
        self.assertEqual(self.request(self.b, self.browser)["error"], "denied")
        self.assertIn("result", self.request(self.a, self.phone))
        self.grant()
        self.sessions.stop(self.phone)
        self.assertEqual(self.request(self.a, self.phone)["error"], "denied")
        self.assertIn("result", self.request(self.b, self.browser))
        self.assertEqual(self.rows[1]["state"], "Booted")

    def test_changed_identity_requires_fresh_selection(self):
        self.rows[1]["runtime"] = "iOS-26"
        self.view["index"] = 1
        for conn, sid in ((self.a, self.phone), (self.b, self.browser)):
            self.assertEqual(self.request(conn, sid)["error"], "adapter_failed")
            self.assertEqual(self.request(conn, sid)["error"], "denied")
        self.rows[1]["runtime"] = "iOS-18"
        self.view["index"] = 0
        self.grant()
        self.assertEqual(self.request(self.a, self.phone)["error"], "adapter_failed")
        self.assertEqual(self.request(self.b, self.browser)["error"], "adapter_failed")

    def test_stale_snapshots_end_both_observations(self):
        self.now = 13
        self.assertEqual(self.request(self.a, self.phone)["error"], "adapter_failed")
        self.assertEqual(self.request(self.b, self.browser)["error"], "adapter_failed")

    def test_duplicate_registration_or_inventory(self):
        with self.assertRaises(ValueError):
            self.sessions.simulator(self.target, lambda: (10, self.rows))
        self.rows.append(dict(self.target))
        self.assertEqual(self.request(self.a, self.phone)["error"], "adapter_failed")
        self.sessions.stop(self.phone)
        self.rows.pop()
        fresh = self.sessions.simulator(self.target, lambda: (10, self.rows))
        self.assertNotEqual(fresh, self.phone)
        self.assertEqual(self.request(self.a, fresh)["error"], "denied")

    def test_registration_does_not_confer_access_or_allow_input_grants(self):
        sid = self.sessions.simulator(self.other, lambda: (10, self.rows))
        self.assertEqual(self.request(self.a, sid)["error"], "denied")
        with self.assertRaises(ValueError):
            self.broker.grant(self.a, sid, scope={"input"}, ttl=10)
        self.assertEqual(self.request(self.a, sid)["error"], "denied")
        self.broker.grant(self.a, sid, scope={"observe"}, ttl=1)
        self.assertEqual(self.request(self.a, sid)["result"]["state"], "Shutdown")
        self.now += 1
        self.assertEqual(self.request(self.a, sid)["error"], "denied")
        self.assertIn("result", self.request(self.a, self.phone))
