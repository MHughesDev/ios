"""Observe-only adapters. Only the trusted local owner supplies snapshots."""
from threading import Lock
from time import monotonic

BROWSER_CAPABILITIES = frozenset({"observe"})
SIMULATOR_CAPABILITIES = frozenset({"observe"})
MAX_AGE_SECONDS = 2


class _Observation:
    def __init__(self, capabilities, read):
        self.capabilities = capabilities
        self._read = read
        self._lock = Lock()

    def observe(self):
        with self._lock:
            if self._read is not None:
                try:
                    return self._read()
                except Exception:
                    # A lost or ambiguous identity requires fresh human selection.
                    self._read = None
        raise RuntimeError("Select the target again")

    def stop(self):
        with self._lock:
            self._read = None

    def input(self, payload):
        raise NotImplementedError("Input unavailable")


class MobileSessions:
    """One owner per broker. Register only from the trusted selection UI."""

    def __init__(self, broker, clock=monotonic):
        self._broker = broker
        self._clock = clock
        self._active = {}
        self._lock = Lock()

    def _register(self, key, capabilities, snapshot, project):
        def read():
            # Snapshot reads are memory-only. Never launch Xcode or call a browser here.
            timestamp, data = snapshot()
            if not 0 <= self._clock() - timestamp <= MAX_AGE_SECONDS:
                raise ValueError("Stale snapshot")
            return project(data)

        adapter = _Observation(capabilities, read)
        adapter.observe()  # Reject ambiguous selections before assigning a session.
        with self._lock:
            if key in self._active:
                raise ValueError("Stop the previous session first")
            sid = self._broker.register(adapter)
            self._active[key] = sid
            return sid

    def stop(self, sid):
        with self._lock:
            self._broker.stop(sid)
            self._active = {key: value for key, value in self._active.items() if value != sid}

    def simulator(self, selected, snapshot):
        fields = ("id", "developer", "runtime", "type")
        identity = tuple(selected[field] for field in fields)
        if not all(identity):
            raise ValueError("Select an available Simulator")

        def project(rows):
            matches = [row for row in rows if row["id"] == identity[0]]
            if len(matches) != 1 or tuple(matches[0][k] for k in fields) != identity:
                raise ValueError("Simulator changed")
            state = matches[0]["state"]
            if state not in ("Booted", "Booting", "Shutting Down", "Shutdown"):
                raise ValueError("Unknown Simulator state")
            return {"kind": "simulator", "state": state}

        return self._register(("simulator", identity[0]), SIMULATOR_CAPABILITIES, snapshot, project)

    def browser(self, workspace_id, snapshot):
        if not isinstance(workspace_id, str) or not workspace_id:
            raise ValueError("Select a saved workspace")

        def project(view):
            rows = view["workspaces"]
            index = view["index"]
            if (view["family"] != "mobile" or type(index) is not int or
                    not 0 <= index < len(rows) or rows[index]["id"] != workspace_id or
                    sum(row["id"] == workspace_id for row in rows) != 1):
                raise ValueError("Workspace changed")
            return {"kind": "browser", "view": "home" if view["active"] is None else "tool"}

        return self._register(("browser", workspace_id), BROWSER_CAPABILITIES, snapshot, project)
