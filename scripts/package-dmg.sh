#!/usr/bin/env bash
# Builds the release dmg: dist/iOS-Emulator-<version>.dmg holding "iOS Emulator.app" (and an /Applications link).
# The headless command is inside the bundle at Contents/MacOS/ios-emulator, the path DeviceLab looks for
# (DeviceLab docs/api/emulator-protocol.md, "Finding the command"). The UI runner build, when given, goes in
# Contents/Resources/Runner, where the emulator looks for it.
#
# Usage: scripts/package-dmg.sh [--runner <devicelab-ios-runner-X-iphonesimulator.zip>]
#
# Environment (all optional; nothing here fails the build when unset):
#   SIGN_IDENTITY    a "Developer ID Application: ..." identity in the keychain. Unset: the app and dmg are ad-hoc signed.
#   NOTARY_APPLE_ID, NOTARY_TEAM_ID, NOTARY_PASSWORD   with SIGN_IDENTITY, the dmg is notarised and stapled.
# Needs macOS with Xcode 16.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "package-dmg.sh needs macOS with Xcode" >&2; exit 2; }
runner_zip=""
if [[ "${1:-}" == --runner ]]; then runner_zip="$2"; fi

version="$("$root/scripts/check-version.sh")"
build="$root/build/package"
dist="$root/dist"
app="$build/iOS Emulator.app"
rm -rf "$build"
mkdir -p "$build" "$dist"

echo "== app $version"
xcodebuild build -project "$root/App/IOSEmulator.xcodeproj" -scheme IOSEmulator -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$build/DerivedData" \
  ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" CODE_SIGNING_ALLOWED=NO
built="$build/DerivedData/Build/Products/Release/iOS Emulator.app"
test -d "$built"
ditto "$built" "$app"

echo "== headless binary"
swift_args=(-c release --arch arm64 --arch x86_64 --product ios-emulator --package-path "$root/Core" --scratch-path "$build/swift")
swift build "${swift_args[@]}"
bin="$(swift build "${swift_args[@]}" --show-bin-path)/ios-emulator"
install -m 755 "$bin" "$app/Contents/MacOS/ios-emulator"
lipo -archs "$app/Contents/MacOS/ios-emulator"

if [[ -n "$runner_zip" ]]; then
  echo "== runner"
  mkdir -p "$app/Contents/Resources/Runner"
  ditto -x -k "$runner_zip" "$app/Contents/Resources/Runner"
fi

echo "== sign"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  sign=(codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY")
  # Inside out: the runner's nested bundles, the headless binary, then the app.
  if [[ -d "$app/Contents/Resources/Runner" ]]; then
    while IFS= read -r nested; do "${sign[@]}" "$nested"; done < <(
      find "$app/Contents/Resources/Runner" \( -name '*.xctest' -o -name '*.framework' -o -name '*.app' \) -depth)
  fi
  "${sign[@]}" "$app/Contents/MacOS/ios-emulator"
  "${sign[@]}" "$app"
else
  echo "no SIGN_IDENTITY: ad-hoc signing (the dmg is unsigned and not notarised)"
  codesign --force --sign - "$app/Contents/MacOS/ios-emulator"
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"

echo "== dmg"
stage="$build/dmg"
mkdir -p "$stage"
ditto "$app" "$stage/iOS Emulator.app"
ln -s /Applications "$stage/Applications"
dmg="$dist/iOS-Emulator-$version.dmg"
rm -f "$dmg"
hdiutil create -volname "iOS Emulator" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"
  if [[ -n "${NOTARY_APPLE_ID:-}" && -n "${NOTARY_TEAM_ID:-}" && -n "${NOTARY_PASSWORD:-}" ]]; then
    echo "== notarise"
    xcrun notarytool submit "$dmg" --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" \
      --password "$NOTARY_PASSWORD" --wait
    xcrun stapler staple "$dmg"
  else
    echo "signed, but no notary credentials: not notarised"
  fi
fi
echo "$dmg"
