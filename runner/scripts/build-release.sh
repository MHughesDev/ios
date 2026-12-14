#!/usr/bin/env bash
# Builds the release archive of the iOS UI runner that DeviceLab pins in the ios_sim engine's components.json:
#   dist/devicelab-ios-runner-<version>-iphonesimulator.zip (+ .sha256)
# containing DeviceLabRunner.xctestrun, Release-iphonesimulator/ (RunnerUITests-Runner.app, RunnerHost.app) and
# manifest.json. Simulator build only (arm64 + x86_64), ad hoc signed. Needs macOS with Xcode 15 or later.
#
# Usage: runner/scripts/build-release.sh [version]     (default: the contents of runner/VERSION)
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
version="${1:-$(tr -d '[:space:]' < "$here/VERSION")}"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "version must be MAJOR.MINOR.PATCH, got '$version'" >&2
  exit 2
fi
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcodebuild >/dev/null; then
  echo "build-release.sh needs macOS with Xcode (xcodebuild)" >&2
  exit 2
fi

name="devicelab-ios-runner-${version}-iphonesimulator"
build="$here/build"
derived="$build/DerivedData"
stage="$build/stage/$name"
dist="$here/dist"
rm -rf "$derived" "$build/stage"
mkdir -p "$stage" "$dist"

xcodebuild build-for-testing \
  -project "$here/DeviceLabRunner.xcodeproj" \
  -scheme DeviceLabRunner \
  -configuration Release \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$derived" \
  ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$version" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual

products="$derived/Build/Products"
shopt -s nullglob
xctestruns=("$products"/DeviceLabRunner_*.xctestrun)
if [[ ${#xctestruns[@]} -ne 1 ]]; then
  echo "expected one .xctestrun in $products, found ${#xctestruns[@]}" >&2
  exit 1
fi
# The .xctestrun refers to the products as __TESTROOT__/Release-iphonesimulator/..., __TESTROOT__ being its own
# directory, so a stable file name next to the same layout keeps it valid.
cp "${xctestruns[0]}" "$stage/DeviceLabRunner.xctestrun"
ditto "$products/Release-iphonesimulator" "$stage/Release-iphonesimulator"
rm -rf "$stage/Release-iphonesimulator/"*.swiftmodule "$stage/Release-iphonesimulator/"*.o \
  "$stage/Release-iphonesimulator/PackageFrameworks" 2>/dev/null || true

# The manifest's protocol and minimum iOS come from the sources, so they cannot drift from what was built: the
# protocol string the runner answers in hello (GuestProtocol/Sources/GuestProtocol/RPC.swift) and the runner
# targets' IPHONEOS_DEPLOYMENT_TARGET (one value across the project).
protocol="$(sed -n 's/^public let guestProtocolVersion = "\(.*\)"$/\1/p' \
  "$here/GuestProtocol/Sources/GuestProtocol/RPC.swift")"
min_ios="$(sed -n 's/.*IPHONEOS_DEPLOYMENT_TARGET = \([0-9.]*\);.*/\1/p' \
  "$here/DeviceLabRunner.xcodeproj/project.pbxproj" | sort -u)"
if [[ -z "$protocol" || -z "$min_ios" || "$min_ios" == *$'\n'* ]]; then
  echo "could not read the protocol ('$protocol') or a single deployment target ('$min_ios')" >&2
  exit 1
fi
xcode_version="$(xcodebuild -version | awk 'NR == 1 {print $2}')"
xcode_build="$(xcodebuild -version | awk '/^Build version/ {print $3}')"
sdk_version="$(xcrun --sdk iphonesimulator --show-sdk-version)"
commit="$(git -C "$here" rev-parse HEAD 2>/dev/null || echo unknown)"
cat > "$stage/manifest.json" <<JSON
{
  "name": "devicelab-ios-runner",
  "version": "$version",
  "protocol": "$protocol",
  "platform": "iphonesimulator",
  "min_ios": "$min_ios",
  "xctestrun": "DeviceLabRunner.xctestrun",
  "test": "RunnerUITests/DeviceLabRunnerTests/testServe",
  "xcode": "$xcode_version",
  "xcode_build": "$xcode_build",
  "sdk": "$sdk_version",
  "commit": "$commit"
}
JSON

archive="$dist/$name.zip"
rm -f "$archive" "$archive.sha256"
(cd "$build/stage" && ditto -c -k --sequesterRsrc --keepParent "$name" "$archive")
(cd "$dist" && shasum -a 256 "$name.zip" > "$name.zip.sha256")
echo "built $archive"
cat "$archive.sha256"
