#!/usr/bin/env python3
"""Fail closed on requested Apple distribution checks. No credentials are printed."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

SIGN = ("MACOS_CERTIFICATE", "MACOS_CERTIFICATE_PASSWORD", "MACOS_SIGN_IDENTITY")
NOTARY = ("APPLE_ID", "APPLE_TEAM_ID", "APPLE_APP_PASSWORD")


class VerificationError(Exception):
    pass


def distribution_mode(env, require_notarization=False):
    def complete(names):
        present = [name for name in names if env.get(name)]
        if present and len(present) != len(names):
            missing = [name for name in names if name not in present]
            raise VerificationError("Incomplete credential configuration: missing " + ", ".join(missing))
        return bool(present)

    signing = complete(SIGN)
    notarizing = complete(NOTARY)
    if notarizing and not signing:
        raise VerificationError("Notarization requires a Developer ID signing identity.")
    if require_notarization and not notarizing:
        raise VerificationError("Production distribution requires complete signing and notarization credentials.")
    return "notarized" if notarizing else "signed" if signing else "development"


def checked(*args):
    """Check return status and inspect output without publishing raw diagnostics."""
    try:
        result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, timeout=120, check=False,
                                env={**os.environ, "LC_ALL": "C"})
    except (OSError, subprocess.TimeoutExpired) as error:
        raise VerificationError(f"{args[0]} could not complete.") from error
    if result.returncode != 0:
        raise VerificationError(f"{args[0]} verification failed (exit {result.returncode}).")
    return result.stdout


def team_for(path):
    details = checked("codesign", "--display", "--verbose=4", str(path))
    if not any(line.startswith("Authority=Developer ID Application:") for line in details.splitlines()):
        raise VerificationError("The artifact is not Developer ID Application signed.")
    team = re.search(r"(?m)^TeamIdentifier=([A-Z0-9]+)$", details)
    if not team:
        raise VerificationError("Missing signing team identifier.")
    return team.group(1)


def verify_dmg(dmg, app, mode, expected_team=""):
    checked("codesign", "--verify", "--strict", str(dmg))
    checked("codesign", "--verify", "--deep", "--strict", str(app))
    team = team_for(dmg)
    if expected_team and team != expected_team:
        raise VerificationError("Disk image signing team does not match the notarization team.")
    if team_for(app) != team:
        raise VerificationError("Application signing team does not match the disk image.")
    headless = app / "Contents" / "MacOS" / "ios-emulator"
    if not headless.is_file():
        raise VerificationError("The disk image lacks the headless executable.")
    checked("codesign", "--verify", "--strict", str(headless))
    if team_for(headless) != team:
        raise VerificationError("Headless executable signing team does not match the application.")
    if mode == "notarized":
        checked("xcrun", "stapler", "validate", str(dmg))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    config = sub.add_parser("mode")
    config.add_argument("--require-notarization", action="store_true")
    verify = sub.add_parser("verify")
    verify.add_argument("dmg", type=Path)
    verify.add_argument("app", type=Path)
    verify.add_argument("--mode", required=True, choices=("signed", "notarized"))
    args = parser.parse_args()
    try:
        if args.command == "mode":
            print(distribution_mode(os.environ, args.require_notarization))
        else:
            expected = os.environ.get("APPLE_TEAM_ID", "")
            if args.mode == "notarized" and not expected:
                raise VerificationError("Notarized verification requires the expected Apple team ID.")
            verify_dmg(args.dmg, args.app, args.mode, expected)
            print(f"Apple DMG distribution checks passed ({args.mode}).")
    except VerificationError as error:
        parser.exit(1, f"Apple distribution verification: {error}\n")


if __name__ == "__main__":
    main()
