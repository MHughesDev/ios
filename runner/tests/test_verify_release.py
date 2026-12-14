"""Tests runner/scripts/verify-release.py against fake archives (no Mac needed).

Run: python -m unittest discover -s runner/tests
"""

import hashlib
import importlib.util
import json
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "verify-release.py"
spec = importlib.util.spec_from_file_location("verify_release", SCRIPT)
vr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vr)

VERSION = "1.2.3"
NAME = f"devicelab-ios-runner-{VERSION}-iphonesimulator"
MANIFEST = {
    "name": "devicelab-ios-runner",
    "version": VERSION,
    "protocol": "devicelab-guest/1",
    "platform": "iphonesimulator",
    "min_ios": "15.0",
    "xctestrun": "DeviceLabRunner.xctestrun",
    "test": "RunnerUITests/DeviceLabRunnerTests/testServe",
    "xcode": "16.4",
    "xcode_build": "16F6",
    "sdk": "18.5",
    "commit": "0" * 40,
}
XCTESTRUN = {
    "__xctestrun_metadata__": {"FormatVersion": 2},
    "TestConfigurations": [{"TestTargets": [{
        "BlueprintName": "RunnerUITests",
        "TestHostPath": "__TESTROOT__/Release-iphonesimulator/RunnerUITests-Runner.app",
        "UITargetAppPath": "__TESTROOT__/Release-iphonesimulator/RunnerHost.app",
    }]}],
}


def build(folder: Path, *, manifest=None, xctestrun=None, drop=(), name=NAME, digest=None) -> Path:
    archive = folder / f"{name}.zip"
    entries = {
        "DeviceLabRunner.xctestrun": plistlib.dumps(xctestrun or XCTESTRUN),
        "manifest.json": json.dumps(manifest or MANIFEST).encode(),
        "Release-iphonesimulator/RunnerUITests-Runner.app/PlugIns/RunnerUITests.xctest/Info.plist": b"x",
        "Release-iphonesimulator/RunnerHost.app/Info.plist": b"x",
    }
    with zipfile.ZipFile(archive, "w") as zf:
        for path, data in entries.items():
            if not any(path.startswith(d) for d in drop):
                zf.writestr(f"{NAME}/{path}", data)
    real = hashlib.sha256(archive.read_bytes()).hexdigest()
    (folder / f"{archive.name}.sha256").write_text(f"{digest or real}  {archive.name}\n")
    return archive


class VerifyReleaseTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def test_good_archive(self):
        self.assertEqual(vr.verify(build(self.dir), VERSION), [])

    def test_wrong_checksum(self):
        errors = vr.verify(build(self.dir, digest="a" * 64), VERSION)
        self.assertTrue(any("sha256" in e for e in errors), errors)

    def test_missing_checksum_file(self):
        archive = build(self.dir)
        (self.dir / f"{archive.name}.sha256").unlink()
        self.assertTrue(any("missing" in e for e in vr.verify(archive, VERSION)))

    def test_version_mismatch(self):
        errors = vr.verify(build(self.dir), "1.2.4")
        self.assertTrue(any("1.2.4" in e for e in errors), errors)

    def test_missing_runner_app(self):
        errors = vr.verify(build(self.dir, drop=("Release-iphonesimulator/RunnerUITests-Runner.app",)), VERSION)
        self.assertTrue(any("RunnerUITests.xctest" in e for e in errors), errors)

    def test_manifest_fields(self):
        manifest = {**MANIFEST, "protocol": "devicelab-guest/2", "xcode": ""}
        del manifest["min_ios"]
        errors = vr.verify(build(self.dir, manifest=manifest), VERSION)
        for field in ("protocol", "xcode", "min_ios"):
            self.assertTrue(any(f"manifest {field}" in e for e in errors), (field, errors))

    def test_absolute_path_in_xctestrun(self):
        xctestrun = {"TestConfigurations": [{"TestTargets": [{
            "TestHostPath": "/Users/runner/DerivedData/Build/Products/Release-iphonesimulator/RunnerUITests-Runner.app",
        }]}]}
        errors = vr.verify(build(self.dir, xctestrun=xctestrun), VERSION)
        self.assertTrue(any("absolute build path" in e for e in errors), errors)
        self.assertTrue(any("__TESTROOT__" in e for e in errors), errors)

    def test_bad_name(self):
        archive = self.dir / "runner.zip"
        archive.write_bytes(b"")
        self.assertEqual(len(vr.verify(archive, None)), 1)


if __name__ == "__main__":
    unittest.main()
