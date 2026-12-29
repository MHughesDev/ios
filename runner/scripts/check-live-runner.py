"""Verify the unpacked runner on the simulator. Read the bearer token from stdin."""

import http.client
import json
import os
import sys
import time

PROTOCOL = "devicelab-guest/1"


def request(port, method, token, timeout=60, *, denied=False):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    params = {"protocol": PROTOCOL} if method == "hello" else {}
    body = json.dumps({"id": 1, "method": method, "params": params})
    try:
        conn.request("POST", "/rpc", body, headers)
        reply = conn.getresponse()
        if reply.status != (401 if denied else 200):
            raise RuntimeError(f"{method} returned unexpected HTTP status {reply.status}")
        if denied:
            return
        obj = json.loads(reply.read(65536))
        if (not isinstance(obj, dict) or obj.get("id") != 1 or "error" in obj
                or not isinstance(obj.get("result"), dict)):
            raise RuntimeError(f"Invalid {method} response")
        return obj["result"]
    finally:
        conn.close()


def require_xcode_process(pid):
    if pid <= 0:
        raise RuntimeError("Expected a positive Xcode process ID")
    # On Windows, os.kill(pid, 0) terminates the target with exit code zero.
    if os.name != "posix":
        raise RuntimeError("The live simulator probe requires POSIX process checks")
    os.kill(pid, 0)


def check(pid, port, version, token, timeout=300):
    if len(token) < 22:
        raise RuntimeError("Missing or invalid smoke-test credential")
    deadline = time.monotonic() + timeout
    while True:
        require_xcode_process(pid)
        try:
            request(port, "health", None, timeout=2, denied=True)
            break
        except (ConnectionRefusedError, ConnectionResetError, TimeoutError):
            if time.monotonic() >= deadline:
                raise RuntimeError("No runner response before the deadline") from None
            time.sleep(1)

    wrong = ("1" if token[0] == "0" else "0") + token[1:]
    request(port, "health", wrong, denied=True)
    hello = request(port, "hello", token)
    guest = hello.get("guest")
    system = hello.get("os")
    if (hello.get("protocol") != PROTOCOL or not isinstance(guest, dict)
            or guest.get("name") != "devicelab-ios-runner" or guest.get("version") != version
            or not isinstance(system, dict) or system.get("family") != "ios"):
        raise RuntimeError("Runner identity, protocol or version mismatch")
    if request(port, "health", token).get("ok") is not True:
        raise RuntimeError("Runner health check failed")
    require_xcode_process(pid)


if __name__ == "__main__":
    try:
        check(int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.stdin.readline().strip())
    except ProcessLookupError:
        sys.exit("Xcode exited before the runner checks completed")
    except RuntimeError as exc:
        sys.exit(str(exc))
    except (OSError, ValueError, http.client.HTTPException):
        # Never print server responses or credentials in Actions output.
        sys.exit("Runner connection failed or returned a malformed response")
    print("Runner authentication, identity and health passed")
