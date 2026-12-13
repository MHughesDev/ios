"""Check a disposable runner's Simulator without publishing its inventory."""
from contextlib import contextmanager
import re
import tempfile
import time
from pathlib import Path

from simulator import Session, devices, host, session, simctl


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


@contextmanager
def stage(phase):
    started = time.monotonic()
    try:
        yield
    except Exception:
        # Simulator diagnostics may include local identities and paths.
        raise SystemExit(f"::error::Simulator check failed during {phase}") from None
    finally:
        print(f"{phase}: {time.monotonic() - started:.1f}s", flush=True)


def running(rows):
    return {(row["developer"], row["runtime"], row["type"], row["id"])
            for row in rows if row["state"] == "Booted"}


def check():
    with stage("discovery"):
        rows = devices()
        existing = running(rows)
        candidates = [d for d in rows if d["state"] == "Shutdown" and "iPhone" in d["type"]]
        print(f"Available shutdown phones: {len(candidates)}")
    with stage("selection"):
        device = candidates[0]
        model = device["type"].split(".")[-1]
        version = device["version"]
        if not (re.fullmatch(r"iPhone-[A-Za-z0-9-]{1,60}", model) and
                re.fullmatch(r"[0-9]{1,3}(?:[.][0-9]{1,3}){0,2}", version)):
            raise ValueError("Unexpected device type or runtime")
        print(f"Selected model: {model}, iOS {version}", flush=True)

    with stage("locked session"), session(device) as live:
        try:
            with stage("boot"):
                live.boot(show=False)
                if not live.owned:
                    raise RuntimeError("Device already in use")
            with stage("screen capture"), tempfile.TemporaryDirectory() as folder:
                capture(device, Path(folder) / "frame.png")
            with stage("reattachment"):
                # The client sees a phone already running before it starts.
                # Keep the runner lock and ownership in the outer harness.
                attached = Session(dict(device))
                attached.boot(show=False, attach_only=True)
                if attached.owned:
                    raise RuntimeError("Client took ownership")
                attached.shutdown()
                if not live.owned or live.observe() != "Booted":
                    raise RuntimeError("Lost ownership")
                print("Client cleanup left harness phone booted", flush=True)
                with tempfile.TemporaryDirectory() as folder:
                    capture(attached.device, Path(folder) / "reattached.png")
        finally:
            with stage("shutdown"):
                live.shutdown()

    if existing:
        with stage("existing devices"):
            if not existing <= running(devices()):
                raise RuntimeError("An existing device changed")
        print(f"Existing devices still running: {len(existing)}")
    else:
        print("Existing devices: none available to verify")
    print("Boot, capture, client reattachment and shutdown passed")


if __name__ == "__main__":
    check()
