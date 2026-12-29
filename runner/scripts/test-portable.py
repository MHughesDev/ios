"""Run the portable runner suite and reject silent or incomplete test runs."""

import re
import subprocess
import sys
from pathlib import Path


def main():
    tests = Path(__file__).resolve().parents[1] / "tests"
    # A terminated child can return zero on Windows without finishing unittest.
    result = subprocess.run(
        [sys.executable, "-I", "-B", "-X", "utf8", "-m", "unittest", "discover", "-s", str(tests)],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8",
    )
    print(result.stdout, end="")
    if result.returncode:
        return 1
    ran = re.search(r"^Ran ([1-9][0-9]*) tests? in ", result.stdout, re.MULTILINE)
    ok = re.search(r"^OK(?: \(skipped=([0-9]+)\))?\s*\Z", result.stdout, re.MULTILINE)
    if not ran or not ok or int(ok[1] or 0) >= int(ran[1]):
        print("No completed, passing runner tests. Check the Python environment and test output.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
