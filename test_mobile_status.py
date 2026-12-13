from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
from io import StringIO
from threading import Event
from time import monotonic
from unittest import TestCase, mock

from mac.orbit.control import Control
from mobile_control import MobileSessions
import mobile_status as status

A = dict(id="one", name="Private", developer="/Local/Xcode", runtime="iOS-18",
         type="iPhone", state="Booted", version="18.1")
B = dict(A, id="two", state="Shutdown")


class StatusTests(TestCase):
    def setUp(self):
        self.broker = Control()
        self.sessions = MobileSessions(self.broker)
        self.inventory = self.enterContext(mock.patch.object(status.simulator, "devices", return_value=[A, B]))
        self.host = self.enterContext(mock.patch.object(status.simulator.host, "run",
                                                      side_effect=AssertionError("Unexpected host command")))
        self.addCleanup(self.host.assert_not_called)

    def request(self, target=A):
        return status.StatusRequest(self.sessions, self.broker, target)

    def test_terminal_consent_is_explicit(self):
        selected = self.enterContext(mock.patch.object(status.simulator, "choose", return_value=A))
        self.enterContext(mock.patch.object(status.sys, "stdin", new=StringIO("YES\n")))
        with redirect_stdout(StringIO()) as output, mock.patch("sys.stderr") as err:
            err.isatty.return_value = True
            self.assertEqual(status.main(), 1)
            selected.assert_not_called()
            with mock.patch("sys.stdin") as terminal:
                terminal.isatty.return_value = True
                selected.return_value = None
                with mock.patch("builtins.input") as ask:
                    self.assertEqual(status.main(), 1)
                    ask.assert_not_called()
                selected.return_value = A
                for answer in ["", "yes", "NO", EOFError(), KeyboardInterrupt()]:
                    with mock.patch("builtins.input", side_effect=[answer]):
                        self.assertEqual(status.main(), 1)
                self.assertEqual(output.getvalue(), "")
                with mock.patch("builtins.input", return_value="YES"):
                    self.assertEqual(status.main(), 0)
                self.assertEqual(output.getvalue(), "Booted\n")
                self.assertNotIn("Private", str(err.mock_calls))
                self.assertNotIn("/Local", str(err.mock_calls))

    def test_concurrent_takeover_discards_pending_result(self):
        pending, release = Event(), Event()
        first, second = self.request(), self.request(B)
        delivered = []

        def read():
            if self.inventory.call_count == 2:
                pending.set()
                if not release.wait(timeout=5):
                    raise TimeoutError
            return [A, B]

        self.inventory.side_effect = read
        with ThreadPoolExecutor(max_workers=2) as pool:
            waiting = pool.submit(first.run, lambda: True, delivered.append)
            try:
                self.assertTrue(pending.wait(timeout=5))
                first.revoke()
                self.assertTrue(pool.submit(second.run, lambda: True, delivered.append).result(timeout=5))
            finally:
                release.set()
            self.assertFalse(waiting.result(timeout=5))
        self.assertEqual(delivered, ["Shutdown"])
        self.assertFalse(second.run(lambda: True, delivered.append))
        self.assertEqual(sum(event[0] == "stop" for event in self.broker.events), 2)

    def test_identity_change_or_missing_target_cannot_deliver(self):
        delivered = mock.Mock()
        for changed in ([], [B], [A, A], [dict(A, developer="/Other")], [dict(A, runtime="iOS-26")]):
            self.inventory.side_effect = [[A], changed]
            self.assertFalse(self.request().run(lambda: True, delivered))
        delivered.assert_not_called()

    def test_changed_selection_before_grant_cannot_deliver(self):
        self.inventory.return_value = [B]
        delivered = mock.Mock()
        with self.assertRaises(RuntimeError):
            self.request().run(lambda: True, delivered)
        delivered.assert_not_called()
        self.assertFalse(self.broker.events)

    def test_stale_final_inventory_cannot_deliver(self):
        delivered = mock.Mock()
        request = status.StatusRequest(self.sessions, self.broker, A,
                                       clock=mock.Mock(side_effect=[monotonic(), 0]))
        self.assertFalse(request.run(lambda: True, delivered))
        delivered.assert_not_called()

    def test_failed_inventory_disconnects(self):
        connection = self.broker.connect()
        self.inventory.side_effect = [[A], RuntimeError("private path")]
        with mock.patch.object(self.broker, "connect", return_value=connection), \
                mock.patch.object(connection, "close", wraps=connection.close) as close:
            with self.assertRaises(RuntimeError):
                self.request().run(lambda: True, self.fail)
            close.assert_called_once()
        self.assertEqual(self.broker.events[-1][0], "stop")
