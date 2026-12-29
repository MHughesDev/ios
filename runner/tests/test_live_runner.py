"""Exercise the release probe over real loopback HTTP, without Xcode."""
import importlib.util
import json
import os
import subprocess
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest.mock import call, patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "check-live-runner.py"
spec = importlib.util.spec_from_file_location("check_live_runner", SCRIPT)
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)

TOKEN = "test-credential-on-loopback-only"


class ProcessTests(unittest.TestCase):
    def test_windows_never_signals_the_target(self):
        with patch.object(probe, "os") as windows:
            windows.name = "nt"
            with self.assertRaisesRegex(RuntimeError, "POSIX"):
                probe.require_xcode_process(123)
            windows.kill.assert_not_called()

    def test_rejects_process_groups_before_signalling(self):
        with patch.object(probe, "os") as posix:
            posix.name = "posix"
            for pid in (0, -1, -123):
                with self.subTest(pid=pid), self.assertRaisesRegex(RuntimeError, "positive"):
                    probe.require_xcode_process(pid)
            posix.kill.assert_not_called()

    @unittest.skipUnless(os.name == "posix", "Requires POSIX process checks")
    def test_posix_detects_live_and_exited_processes(self):
        probe.require_xcode_process(os.getpid())
        with subprocess.Popen([sys.executable, "-I", "-B", "-c", "pass"]) as child:
            child.wait(timeout=10)
        with self.assertRaises(ProcessLookupError):
            probe.require_xcode_process(child.pid)


class Runner(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        auth = self.headers.get("Authorization")
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.calls.append((auth, self.path, request))
        if auth != "Bearer " + TOKEN:
            self.send_response(200 if auth == self.server.accept_extra else 401)
            self.end_headers()
            return
        self.send_response(200)
        self.end_headers()
        result = self.server.hello if request["method"] == "hello" else self.server.health
        self.wfile.write(json.dumps({"id": 1, "result": result}).encode())


class SmokeTests(unittest.TestCase):
    def setUp(self):
        self.server = server = HTTPServer(("127.0.0.1", 0), Runner)
        server.hello = {"protocol": "devicelab-guest/1", "os": {"family": "ios"},
                        "guest": {"name": "devicelab-ios-runner", "version": "1.0.0"}}
        server.health = {"ok": True}
        server.calls = []
        server.accept_extra = False
        thread = threading.Thread(target=server.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)

    def run_probe(self, process_results=None):
        with patch.object(probe, "require_xcode_process", side_effect=process_results) as alive:
            probe.check(os.getpid(), self.server.server_port, "1.0.0", TOKEN, timeout=0)
        self.assertEqual(alive.call_args_list, [call(os.getpid()), call(os.getpid())])

    def test_rejects_missing_and_wrong_bearers_then_verifies_identity_and_health(self):
        self.run_probe()
        calls = self.server.calls
        self.assertEqual([c[2]["method"] for c in calls], ["health", "health", "hello", "health"])
        self.assertIsNone(calls[0][0])
        self.assertNotIn(calls[1][0], (None, "Bearer " + TOKEN))
        for header, path, body in calls[2:]:
            self.assertEqual(header, "Bearer " + TOKEN)
            self.assertEqual(path, "/rpc")
            self.assertNotIn(TOKEN, json.dumps(body))

    def test_anonymous_access_blocks_publication(self):
        self.server.accept_extra = None
        with self.assertRaisesRegex(RuntimeError, "status"):
            self.run_probe()

    def test_wrong_token_access_blocks_publication(self):
        self.server.accept_extra = "Bearer 0" + TOKEN[1:]
        with self.assertRaisesRegex(RuntimeError, "status"):
            self.run_probe()

    def test_wrong_version(self):
        self.server.hello["guest"]["version"] = "0.9.9"
        with self.assertRaisesRegex(RuntimeError, "mismatch"):
            self.run_probe()

    def test_wrong_protocol(self):
        self.server.hello["protocol"] = "devicelab-emu/1"
        with self.assertRaisesRegex(RuntimeError, "mismatch"):
            self.run_probe()

    def test_unhealthy(self):
        self.server.health = {"ok": "false"}
        with self.assertRaisesRegex(RuntimeError, "health"):
            self.run_probe()

    def test_xcode_exited(self):
        with self.assertRaises(ProcessLookupError):
            self.run_probe(ProcessLookupError)
        self.assertEqual(self.server.calls, [])

    def test_xcode_exited_during_probe(self):
        with self.assertRaises(ProcessLookupError):
            self.run_probe([None, ProcessLookupError])
        self.assertEqual(self.server.calls[-1][2]["method"], "health")

    def test_listener_timeout(self):
        with patch.object(probe, "request", side_effect=ConnectionRefusedError):
            with self.assertRaisesRegex(RuntimeError, "deadline"):
                self.run_probe()
