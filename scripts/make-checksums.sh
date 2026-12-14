#!/usr/bin/env bash
# Writes the release's checksum files in dist/ and checks them:
#   SHA256SUMS                       one line per release file, "<sha256>  <file name>" (shasum -a 256 format)
#   iOS-Emulator-<version>.dmg.sha256  the dmg's line alone, the same format as the runner archive's .zip.sha256
# The runner archive's own .sha256 (written by runner/scripts/build-release.sh) is kept as it is.
#
# Usage: scripts/make-checksums.sh [dist]      (default: dist/ in the repository)
set -euo pipefail
dist="${1:-$(cd "$(dirname "$0")/.." && pwd)/dist}"
cd "$dist"
shopt -s nullglob
files=(iOS-Emulator-*.dmg devicelab-ios-runner-*-iphonesimulator.zip)
if [[ ${#files[@]} -eq 0 ]]; then echo "no release files in $dist" >&2; exit 1; fi
sha() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
rm -f SHA256SUMS
sha "${files[@]}" > SHA256SUMS
for f in iOS-Emulator-*.dmg; do sha "$f" > "$f.sha256"; done
sha -c SHA256SUMS
for f in iOS-Emulator-*.dmg.sha256 devicelab-ios-runner-*.zip.sha256; do sha -c "$f"; done
cat SHA256SUMS
