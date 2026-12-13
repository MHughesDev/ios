"""Check a disposable runner's Simulator without publishing its inventory."""
import tempfile
import time
from pathlib import Path

from simulator import devices, host, session, simctl


def capture(device, output):
    for attempt in range(6):
        try:
            simctl(device["developer"], "io", device["id"], "screenshot", str(output))
            if output.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
                return
        except (OSError, host.HostError):
            pass
        if attempt < 5:
            time.sleep(5)
    raise RuntimeError("No valid frame")


def check():
    phase = "discovery"
    try:
        candidates = [d for d in devices() if d["state"] == "Shutdown" and "iPhone" in d["type"]]
        print(f"Available shutdown phones: {len(candidates)}")
        phase = "selection"
        device = candidates[0]
        phase = "boot"
        with session(device) as live:
            try:
                live.boot(show=False)
                if not live.owned:
                    raise RuntimeError("Device already in use")
                phase = "screen capture"
                with tempfile.TemporaryDirectory() as folder:
                    capture(device, Path(folder) / "frame.png")
            finally:
                try:
                    live.shutdown()
                except host.HostError:
                    phase = "shutdown"
                    raise
    except Exception:
        # Simulator diagnostics can contain device identities and local paths.
        raise SystemExit(f"::error::Simulator check failed during {phase}") from None
    print("Boot, screen capture and shutdown passed")


if __name__ == "__main__":
    check()
