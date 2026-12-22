#!/bin/bash
# Build Photo Vault for macOS (Mac Catalyst, same codebase as iOS)
# and open it. One command from the repo root:
#
#     sh scripts/build-macos.sh
#
# Output: build/PhotoVault.app  (also opened for you)
# Requires: Xcode 15+ on macOS 14+. No Apple Developer account needed
# for running on your own Mac (ad-hoc signing).
set -euo pipefail

fail() { echo "" >&2; echo "BUILD FAILED: $1" >&2; echo "Fix the above and run again: sh scripts/build-macos.sh" >&2; exit 1; }
trap 'fail "unexpected error at line $LINENO (see output above)"' ERR

echo "== Photo Vault for macOS - preflight =="

if [ "$(uname -s)" != "Darwin" ]; then
  fail "this script builds the Mac app and must run on a Mac."
fi
MACOS_VER="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VER%%.*}"
echo "macOS $MACOS_VER"
[ "$MACOS_MAJOR" -ge 14 ] || fail "macOS 14 or newer is required (you have $MACOS_VER). Update macOS in System Settings > General > Software Update."

command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found. Install Xcode 15+ from the Mac App Store, open it once, then run: sudo xcode-select -s /Applications/Xcode.app"
XCODE_VER="$(xcodebuild -version | head -1 | awk '{print $2}')"
XCODE_MAJOR="${XCODE_VER%%.*}"
echo "Xcode $XCODE_VER"
[ "$XCODE_MAJOR" -ge 15 ] || fail "Xcode 15 or newer is required (you have $XCODE_VER). Update Xcode in the Mac App Store."

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

FREE_KB="$(df -k "$ROOT" | awk 'NR==2 {print $4}')"
if [ -n "$FREE_KB" ] && [ "$FREE_KB" -lt 2097152 ]; then
  fail "less than 2 GB free disk space. Free some space and run again."
fi
echo "Disk space ok"

echo "== Fonts (build-time only, SHA-256 verified) =="
sh ios/fetch-fonts.sh || fail "font fetch failed (see above - usually no internet)."

echo "== Building (Release, Mac Catalyst, ad-hoc signed) =="
rm -rf build/DerivedData build/PhotoVault.app
if ! xcodebuild \
  -project ios/PhotoVault.xcodeproj \
  -scheme PhotoVault \
  -configuration Release \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
  build; then
  fail "xcodebuild reported errors (scroll up for the first 'error:' line)."
fi

APP="$(find build/DerivedData/Build/Products -maxdepth 2 -name 'PhotoVault.app' | head -1)"
[ -n "$APP" ] || fail "build finished but PhotoVault.app was not produced."
cp -R "$APP" build/PhotoVault.app
[ -x "build/PhotoVault.app/Contents/MacOS/PhotoVault" ] || fail "PhotoVault.app is missing its executable."

trap - ERR
echo ""
echo "BUILD SUCCEEDED"
echo "  App:  $ROOT/build/PhotoVault.app ($(du -sh build/PhotoVault.app | awk '{print $1}'))"
echo "  To keep it: drag build/PhotoVault.app into /Applications."
echo "  Opening it now..."
open build/PhotoVault.app || echo "  (Could not auto-open; double-click build/PhotoVault.app in Finder.)"
