#!/bin/bash
# Build Photo Vault for iOS.
#
# Simulator (no signing, just try it):
#     sh scripts/build-ios.sh
# Your iPhone: open ios/PhotoVault.xcodeproj in Xcode, pick your
# Personal Team + iPhone, press Cmd+R (see docs/IOS.md Route A).
set -euo pipefail
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "error: xcodebuild not found. Install Xcode 15+ from the Mac App Store," >&2
  echo "then run: sudo xcode-select -s /Applications/Xcode.app" >&2
  exit 1
fi
XCODE_VER="$(xcodebuild -version | head -1 | awk '{print $2}')"
echo "Using Xcode $XCODE_VER"
if [ "${XCODE_VER%%.*}" -lt 15 ]; then
  echo "BUILD FAILED: Xcode 15 or newer is required (you have $XCODE_VER)." >&2
  exit 1
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
sh ios/fetch-fonts.sh
xcodebuild \
  -project ios/PhotoVault.xcodeproj \
  -scheme PhotoVault \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData-iOS \
  CODE_SIGNING_ALLOWED=NO \
  build
echo "BUILD SUCCEEDED (iOS Simulator, unsigned)."
echo "Simulator build OK. To run: open ios/PhotoVault.xcodeproj in Xcode,"
echo "choose an iPhone simulator (or your iPhone) and press Cmd+R."
