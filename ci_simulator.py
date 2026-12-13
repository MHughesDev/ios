"""Check a disposable runner's Simulator without publishing its inventory."""
import tempfile
import time
from pathlib import Path

from simulator import boot, devices, host


def capture(udid, output):
    for attempt in range(6):
        try:
            host.run("/usr/bin/xcrun", "simctl", "io", udid, "screenshot", str(output))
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
        try:
            boot(device, show=False)
            phase = "screen capture"
            with tempfile.TemporaryDirectory() as folder:
                capture(device["id"], Path(folder) / "frame.png")
        finally:
            try:
                host.run("/usr/bin/xcrun", "simctl", "shutdown", device["id"], timeout=90)
            except host.HostError:
                phase = "shutdown"
                raise
    except Exception:
        # Simulator diagnostics can contain device identities and local paths.
        raise SystemExit(f"::error::Simulator check failed during {phase}") from None
    print("Boot, screen capture and shutdown passed")


if __name__ == "__main__":
    check()
