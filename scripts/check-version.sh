#!/usr/bin/env bash
# Prints the app's version after checking that every place that carries it agrees: EmulatorVersion.current (what
# `ios-emulator --version` and the update check use) and MARKETING_VERSION in the Xcode project (the app's
# CFBundleShortVersionString). With an argument, the version must also equal it (a release tag's version).
# Runs on Linux and macOS.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
core="$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' "$root/Core/Sources/EmulatorCore/Version.swift")"
project="$(sed -n 's/.*MARKETING_VERSION = \(.*\);.*/\1/p' "$root/App/IOSEmulator.xcodeproj/project.pbxproj" | sort -u)"
if ! [[ "$core" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "EmulatorVersion.current is '$core', not MAJOR.MINOR.PATCH" >&2
  exit 1
fi
if [[ "$project" != "$core" ]]; then
  echo "MARKETING_VERSION in the Xcode project is '$(echo $project)', EmulatorVersion.current is $core" >&2
  exit 1
fi
if [[ $# -gt 0 && "${1#v}" != "$core" ]]; then
  echo "the release is ${1#v} but the sources say $core. Bump Version.swift and MARKETING_VERSION first." >&2
  exit 1
fi
echo "$core"
