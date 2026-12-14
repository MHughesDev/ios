#!/usr/bin/env python3
"""Checks a runner release archive before it is published, and the same archive after DeviceLab downloads it.

Usage: runner/scripts/verify-release.py <devicelab-ios-runner-<version>-iphonesimulator.zip> [--version X.Y.Z]

Checks that the .sha256 next to the zip names the zip and matches it, that the zip holds one top-level folder named
after the archive with DeviceLabRunner.xctestrun, Release-iphonesimulator/ (RunnerUITests-Runner.app with
PlugIns/RunnerUITests.xctest, and RunnerHost.app) and manifest.json, that the manifest carries the version, the
protocol the runner serves, the minimum iOS and the Xcode it was built with, and that the .xctestrun has no
absolute build paths (it must find the products through __TESTROOT__). Standard library only.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import re
import sys
import zipfile
from pathlib import Path

RUNNER = Path(__file__).resolve().parent.parent
NAME_RE = re.compile(r"^devicelab-ios-runner-(\d+\.\d+\.\d+)-iphonesimulator$")
VERSION_RE = re.compile(r"^\d+(\.\d+){1,2}$")


def expected_protocol() -> str:
    rpc = RUNNER / "GuestProtocol" / "Sources" / "GuestProtocol" / "RPC.swift"
    match = re.search(r'^public let guestProtocolVersion = "(.+)"$', rpc.read_text(), re.M)
    if not match:
        raise SystemExit(f"cannot read guestProtocolVersion from {rpc}")
    return match.group(1)


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify(archive: Path, version: str | None) -> list[str]:
    errors: list[str] = []
    name = archive.name.removesuffix(".zip")
    match = NAME_RE.match(name)
    if not archive.name.endswith(".zip") or not match:
        return [f"{archive.name}: not named devicelab-ios-runner-<MAJOR.MINOR.PATCH>-iphonesimulator.zip"]
    if version and match.group(1) != version:
        errors.append(f"archive version {match.group(1)} is not {version}")
    version = version or match.group(1)

    sums = archive.with_name(archive.name + ".sha256")
    if not sums.is_file():
        errors.append(f"missing {sums.name}")
    else:
        fields = sums.read_text().split()
        actual = sha256_of(archive)
        if len(fields) != 2 or fields[1].lstrip("*") != archive.name:
            errors.append(f"{sums.name} must be '<sha256>  {archive.name}', got {sums.read_text().strip()!r}")
        elif fields[0].lower() != actual:
            errors.append(f"{sums.name} says {fields[0]}, the zip is {actual}")

    with zipfile.ZipFile(archive) as zf:
        names = [n for n in zf.namelist() if not n.startswith("__MACOSX/")]
        tops = {n.split("/", 1)[0] for n in names}
        if tops != {name}:
            errors.append(f"expected one top-level folder {name}/, found {sorted(tops)}")
        files = set(names)
        prefixes = {n.rstrip("/") for n in names} | {p for n in names for p in _parents(n)}
        for required in (
            "DeviceLabRunner.xctestrun",
            "manifest.json",
            "Release-iphonesimulator/RunnerUITests-Runner.app/PlugIns/RunnerUITests.xctest",
            "Release-iphonesimulator/RunnerHost.app",
        ):
            if f"{name}/{required}" not in prefixes:
                errors.append(f"missing {name}/{required}")

        manifest_path = f"{name}/manifest.json"
        if manifest_path in files:
            errors += check_manifest(json.loads(zf.read(manifest_path)), version)
        xctestrun_path = f"{name}/DeviceLabRunner.xctestrun"
        if xctestrun_path in files:
            errors += check_xctestrun(zf.read(xctestrun_path))
    return errors


def _parents(path: str):
    parts = path.rstrip("/").split("/")
    for i in range(1, len(parts)):
        yield "/".join(parts[:i])


def check_manifest(manifest: dict, version: str) -> list[str]:
    errors = []
    want = {
        "name": "devicelab-ios-runner",
        "version": version,
        "protocol": expected_protocol(),
        "platform": "iphonesimulator",
        "xctestrun": "DeviceLabRunner.xctestrun",
        "test": "RunnerUITests/DeviceLabRunnerTests/testServe",
    }
    for key, value in want.items():
        if manifest.get(key) != value:
            errors.append(f"manifest {key} is {manifest.get(key)!r}, expected {value!r}")
    for key in ("min_ios", "xcode", "sdk"):
        if not VERSION_RE.match(str(manifest.get(key, ""))):
            errors.append(f"manifest {key} is {manifest.get(key)!r}, expected a version number")
    if not manifest.get("commit"):
        errors.append("manifest has no commit")
    return errors


def check_xctestrun(data: bytes) -> list[str]:
    try:
        plist = plistlib.loads(data)
    except Exception as exc:  # noqa: BLE001 - any parse failure is a broken archive
        return [f"DeviceLabRunner.xctestrun does not parse as a plist: {exc}"]
    strings: list[str] = []
    _collect(plist, strings)
    bad = sorted({s for s in strings if "/DerivedData/" in s or s.startswith("/Users/")})
    errors = [f"DeviceLabRunner.xctestrun has an absolute build path: {s}" for s in bad]
    if not any("__TESTROOT__" in s for s in strings):
        errors.append("DeviceLabRunner.xctestrun never refers to __TESTROOT__")
    return errors


def _collect(value, out: list[str]) -> None:
    if isinstance(value, str):
        out.append(value)
    elif isinstance(value, dict):
        for v in value.values():
            _collect(v, out)
    elif isinstance(value, list):
        for v in value:
            _collect(v, out)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("archive", type=Path)
    parser.add_argument("--version", help="the version the archive must carry (default: the one in its name)")
    args = parser.parse_args()
    errors = verify(args.archive, args.version)
    for error in errors:
        print(f"verify-release: {error}", file=sys.stderr)
    if not errors:
        print(f"verify-release: {args.archive.name} OK")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
