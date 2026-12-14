#!/usr/bin/env bash
# Opens a release dmg and checks what DeviceLab and the person rely on: the app, the headless command at
# Contents/MacOS/ios-emulator answering `--protocols` (devicelab-emu/1) with the app's version, the runner
# build (when expected) and a launch of the app itself (`--render-screenshots`, which draws offscreen and exits).
#
# Usage: scripts/verify-dmg.sh <iOS-Emulator-X.dmg> [--runner-version X.Y.Z]
set -euo pipefail
dmg="$1"; shift
runner_version=""
if [[ "${1:-}" == --runner-version ]]; then runner_version="$2"; fi
[[ "$(uname -s)" == Darwin ]] || { echo "verify-dmg.sh needs macOS" >&2; exit 2; }

expected="$("$(cd "$(dirname "$0")" && pwd)/check-version.sh")"
mount="$(mktemp -d)"
trap 'hdiutil detach "$mount" -quiet -force || true; rmdir "$mount" 2>/dev/null || true' EXIT
hdiutil attach "$dmg" -mountpoint "$mount" -nobrowse -readonly -quiet

app="$mount/iOS Emulator.app"
test -d "$app" || { echo "::error::no 'iOS Emulator.app' in the dmg"; exit 1; }
test -L "$mount/Applications" || { echo "::error::no Applications link in the dmg"; exit 1; }
headless="$app/Contents/MacOS/ios-emulator"
test -x "$headless" || { echo "::error::$headless is missing or not executable"; exit 1; }
test -x "$app/Contents/MacOS/iOS Emulator" || { echo "::error::the app executable is missing"; exit 1; }

plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ "$plist_version" == "$expected" ]] || { echo "::error::Info.plist says $plist_version, expected $expected"; exit 1; }
codesign --verify --strict "$app"

line="$("$headless" --protocols)"
echo "$line"
echo "$line" | python3 -c '
import json, sys
d = json.loads(sys.stdin.readline())
assert d["name"] == "ios-emulator", d
assert d["protocols"] == ["devicelab-emu/1"], d
assert d["version"] == sys.argv[1], d
' "$expected"
"$headless" --version | grep -q "devicelab-emu/1"

if [[ -n "$runner_version" ]]; then
  manifest="$app/Contents/Resources/Runner/devicelab-ios-runner-$runner_version-iphonesimulator/manifest.json"
  test -f "$manifest" || { echo "::error::the runner build is not in the app: $manifest"; exit 1; }
  grep -q 'devicelab-guest/1' "$manifest"
fi

out="$(mktemp -d)"
"$app/Contents/MacOS/iOS Emulator" --render-screenshots "$out"
test "$(ls "$out"/*.png | wc -l)" -ge 1
rm -rf "$out"
echo "dmg ok: $dmg ($expected, headless at Contents/MacOS/ios-emulator)"
