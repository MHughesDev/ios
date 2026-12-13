"""Two-target acceptance checks against the pinned in-process control broker."""
from concurrent.futures import ThreadPoolExecutor
from itertools import count
from threading import Event
from unittest import TestCase

from mac.orbit.control import Control
from mobile_control import MobileSessions


class ConsentBoundaryTests(TestCase):
    def setUp(self):
        self.now = 10
        self.timestamp = 10
        self.ids = count()
        self.broker = Control(clock=lambda: self.now)
        self.sessions = MobileSessions(self.broker, clock=lambda: self.now)
        self.left, self.right = self.broker.connect(), self.broker.connect()
        phone = dict(name="private-name", developer="/private-path", type="phone",
                     runtime="private-runtime", id="private-left", state="Booted")
        sibling = dict(phone, id="private-right", state="Shutdown")
        self.rows = [sibling, phone]
        self.reads = 0
        self.before_read = lambda: None

        def selected():
            self.reads += 1
            self.before_read()
            return self.timestamp, self.rows

        self.a = self.sessions.simulator(phone, selected)
        self.b = self.sessions.simulator(sibling, lambda: (self.now, self.rows))
        self.broker.grant(self.left, self.a, scope={"observe"}, ttl=10)
        self.broker.grant(self.right, self.b, scope={"observe"}, ttl=10)

    def read(self, connection, session):
        answer = connection.request(dict(v=1, id=str(next(self.ids)), session=session,
                                         op="observe", payload={}))
        answer.pop("id")
        return answer

    def assert_sibling(self):
        self.assertEqual(self.read(self.right, self.b),
                         {"result": {"kind": "simulator", "state": "Shutdown"}})

    def test_revoke_orders_an_inflight_observation_before_the_cutoff(self):
        # The broker serializes consent with synchronous reads. Hold one inside
        # its callback until a revocation has been requested, without sleeping.
        inside, finish, requested = Event(), Event(), Event()

        def hold():
            inside.set()
            self.assertTrue(finish.wait(5))

        def revoke():
            requested.set()
            self.broker.revoke(self.a)

        self.before_read = hold
        with ThreadPoolExecutor(max_workers=2) as pool:
            pending = pool.submit(self.read, self.left, self.a)
            try:
                self.assertTrue(inside.wait(5))
                cutoff = pool.submit(revoke)
                self.assertTrue(requested.wait(5))
            finally:
                finish.set()
            cutoff.result(timeout=5)
            self.assertEqual(pending.result(timeout=5),
                             {"result": {"kind": "simulator", "state": "Booted"}})

        self.assertEqual(list(self.broker.events)[-2:],
                         [("observe", self.a, "ok"), ("revoke", self.a, "ok")])
        reads = self.reads
        self.assertEqual(self.read(self.left, self.a), {"error": "denied"})
        self.assertEqual(self.reads, reads)
        self.assert_sibling()

    def test_snapshot_boundary_and_clock_skew(self):
        self.now += 2
        self.assertEqual(self.read(self.left, self.a),
                         {"result": {"kind": "simulator", "state": "Booted"}})
        self.timestamp = self.now + 0.01
        self.assertEqual(self.read(self.left, self.a), {"error": "adapter_failed"})
        self.timestamp = self.now
        self.assertEqual(self.read(self.left, self.a), {"error": "denied"})
        self.assert_sibling()

    def test_pause_and_disconnect_require_new_consent(self):
        self.broker.pause()
        with self.assertRaises(ValueError):
            self.broker.grant(self.left, self.a, scope={"observe"})
        self.broker.resume()
        for owner, session in ((self.left, self.a), (self.right, self.b)):
            self.assertEqual(self.read(owner, session), {"error": "denied"})
            self.broker.grant(owner, session, scope={"observe"})
        self.left.close()
        replacement = self.broker.connect()
        self.assertEqual(self.read(replacement, self.a), {"error": "denied"})
        with self.assertRaises(ValueError):
            self.broker.grant(self.left, self.a, scope={"observe"})
        self.assert_sibling()

    def test_projection_and_failure_never_disclose_private_content(self):
        view = dict(family="mobile", index=0, active="private-tool",
                    workspaces=[dict(id="private-workspace", note="private-text")])
        browser = self.sessions.browser("private-workspace", lambda: (self.now, view))
        self.broker.grant(self.left, browser, scope={"observe"})
        self.assertEqual(self.read(self.left, browser),
                         {"result": {"kind": "browser", "view": "tool"}})

        def failed():
            raise RuntimeError("private-host-error")

        self.before_read = failed
        self.assertEqual(self.read(self.left, self.a), {"error": "adapter_failed"})
        self.assertEqual(self.read(self.left, browser),
                         {"result": {"kind": "browser", "view": "tool"}})
        self.assert_sibling()
        self.assertNotIn("private-", repr(self.broker.events))
