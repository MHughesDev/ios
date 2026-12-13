"""Ask a human to authorize one local Simulator lifecycle status."""
import sys
import threading
import time

from mac.orbit.control import Control
from mobile_control import MobileSessions
import simulator


class StatusRequest:
    """One trusted owner, one selection and at most one synchronous delivery."""

    def __init__(self, sessions, broker, selected, *, clock=time.monotonic):
        self.sessions = sessions
        self.broker = broker
        self.selected = {key: selected[key] for key in ("id", "developer", "runtime", "type")}
        self.clock = clock
        self._lock = threading.Lock()
        self._started = self._closed = False
        self._sid = self._conn = None

    def revoke(self):
        with self._lock:
            if self._closed:
                return
            self._closed = True
            try:
                if self._sid is not None:
                    self.broker.takeover(self._sid)
                    self.sessions.stop(self._sid)
            finally:
                if self._conn is not None:
                    self._conn.close()

    def run(self, approve, deliver):
        with self._lock:
            if self._started or self._closed:
                return False
            self._started = True
        try:
            if approve() is not True:
                return False
            with self._lock:
                if self._closed:
                    return False
            # Inventory reads can block. Keep them outside all broker and
            # delivery locks so revocation can complete while a read is pending.
            snapshot = self.clock(), simulator.devices()
            with self._lock:
                if self._closed:
                    return False
                self._sid = self.sessions.simulator(self.selected, lambda: snapshot)
                self._conn = self.broker.connect()
                self.broker.grant(self._conn, self._sid, scope={"observe"}, ttl=10)

            snapshot = self.clock(), simulator.devices()
            with self._lock:
                if self._closed:
                    return False
                reply = self._conn.request({"v": 1, "id": "status", "session": self._sid,
                                            "op": "observe", "payload": {}})
                if "result" not in reply:
                    return False
                # Serialize final delivery with takeover. No pending callback
                # can run after revoke() returns.
                deliver(reply["result"]["state"])
                return True
        finally:
            self.revoke()


def approve():
    print("Allow one local status check for the selected device? Only its power state "
          "will be printed. Press Ctrl+C to cancel, or type YES to allow.", file=sys.stderr)
    return input().strip() == "YES"


def main():
    if not sys.stdin.isatty() or not sys.stderr.isatty():
        print("Run in an interactive terminal to confirm the selection.", file=sys.stderr)
        return 1
    try:
        rows = simulator.devices()
        if not rows:
            print("No available devices. Run python3 readiness.py.", file=sys.stderr)
            return 1
        selected = simulator.choose(rows, status_only=True)
        if selected is None:
            return 1
        broker = Control()
        request = StatusRequest(MobileSessions(broker), broker, selected)
        if request.run(approve, print):
            return 0
    except (EOFError, KeyboardInterrupt):
        pass
    except Exception:
        print("Status unavailable. Check readiness and select the device again.", file=sys.stderr)
        return 1
    print("No status shared.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
