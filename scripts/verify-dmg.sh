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

scripts_dir="$(cd "$(dirname "$0")" && pwd)"
expected="$("$scripts_dir/check-version.sh")"
mount="$(mktemp -d)"
out=""
cleanup() {
  if [[ -n "$out" ]]; then rm -rf "$out"; fi
  hdiutil detach "$mount" -quiet -force || true
  rmdir "$mount" 2>/dev/null || true
}
trap cleanup EXIT
hdiutil attach "$dmg" -mountpoint "$mount" -nobrowse -readonly -quiet

app="$mount/iOS Emulator.app"
test -d "$app" || { echo "::error::no 'iOS Emulator.app' in the dmg"; exit 1; }
test -L "$mount/Applications" || { echo "::error::no Applications link in the dmg"; exit 1; }
headless="$app/Contents/MacOS/ios-emulator"
test -x "$headless" || { echo "::error::$headless is missing or not executable"; exit 1; }
test -x "$app/Contents/MacOS/iOS Emulator" || { echo "::error::the app executable is missing"; exit 1; }

# Both release binaries are built for Intel and Apple silicon. Inspect the
# mounted files, since a successful launch exercises only the runner's own CPU.
for binary in "$app/Contents/MacOS/iOS Emulator" "$headless"; do
  arches="$(lipo -archs "$binary")"
  for arch in arm64 x86_64; do
    [[ " $arches " == *" $arch "* ]] || { echo "::error::$binary lacks $arch (found $arches)"; exit 1; }
  done
done

plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ "$plist_version" == "$expected" ]] || { echo "::error::Info.plist says $plist_version, expected $expected"; exit 1; }
codesign --verify --strict "$app"
# Development builds keep the original structural checks. Signed distribution
# has additional acceptance requirements; never silently downgrade an unknown mode.
case "${APPLE_DISTRIBUTION_MODE:-development}" in
  signed|notarized)
    python3 "$scripts_dir/apple_distribution.py" verify "$dmg" "$app" --mode "$APPLE_DISTRIBUTION_MODE"
    ;;
  development) ;;
  *) echo "Unknown Apple distribution mode" >&2; exit 1 ;;
esac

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
  # Ask the shipped executable to resolve the bundled runner before inspecting
  # the files independently. A developer's environment cannot supply this runner.
  embedded_version="$("$headless" --check-bundled-runner)"
  [[ "$embedded_version" == "$runner_version" ]] || { echo "::error::Headless command found the wrong embedded runner"; exit 1; }
  runner="$app/Contents/Resources/Runner/devicelab-ios-runner-$runner_version-iphonesimulator"
  python3 - "$runner" "$runner_version" <<'PY'
import json, os, plistlib, sys
from pathlib import Path

root = Path(sys.argv[1])
manifest = json.loads((root / "manifest.json").read_text())
expected = {
    "name": "devicelab-ios-runner", "version": sys.argv[2], "platform": "iphonesimulator",
    "protocol": "devicelab-guest/1", "xctestrun": "DeviceLabRunner.xctestrun",
    "test": "RunnerUITests/DeviceLabRunnerTests/testServe",
}
for key, value in expected.items():
    if manifest.get(key) != value:
        sys.exit(f"::error::Embedded runner has invalid {key}, expected {value}")
run = plistlib.loads((root / expected["xctestrun"]).read_bytes())
if not isinstance(run, dict) or not run:
    sys.exit("::error::Embedded .xctestrun is empty or invalid")
products = root / "Release-iphonesimulator"
runner = products / "RunnerUITests-Runner.app"
for bundle in (products / "RunnerHost.app", runner, runner / "PlugIns" / "RunnerUITests.xctest"):
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    name = info.get("CFBundleExecutable")
    if not name or Path(name).name != name or not (bundle / name).is_file() or not (bundle / name).stat().st_size:
        sys.exit(f"::error::Missing runner component in {bundle}")
    # The test plug-in is loaded by XCTest. Only app entry points need execute permission.
    if bundle.suffix == ".app" and not os.access(bundle / name, os.X_OK):
        sys.exit(f"::error::Non-executable runner application in {bundle}")
PY
fi

out="$(mktemp -d)"
"$app/Contents/MacOS/iOS Emulator" --render-screenshots "$out"
python3 - "$out" <<'PY'
import struct, sys
from pathlib import Path

for name in (
    "window-iphone16-75", "window-iphone16-landscape",
    "skin-iphone-se-home-button", "skin-iphone-13-notch", "skin-iphone-16-island",
    "skin-iphone-16-pro-max", "skin-ipad-9-home-button", "skin-ipad-air-edge-to-edge",
    "scale-50", "scale-75", "scale-100", "scale-pixel-accurate",
    "fullscreen-portrait", "fullscreen-landscape",
):
    path = Path(sys.argv[1]) / f"{name}.png"
    with path.open("rb") as image:
        header = image.read(24)
        image.seek(-12, 2)
        end = image.read()
    if (len(header) != 24 or header[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
            or end != b"\x00\x00\x00\x00IEND\xaeB\x60\x82"):
        sys.exit(f"::error::Invalid PNG output for {name}")
    dimensions = struct.unpack(">II", header[16:])
    if min(dimensions) == 0 or (name.startswith("fullscreen-") and dimensions != (960, 540)):
        sys.exit(f"::error::Unexpected dimensions for {name}: {dimensions}")
PY
echo "dmg ok: $dmg ($expected, headless at Contents/MacOS/ios-emulator)"
