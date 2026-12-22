#!/bin/sh
# Build Photo Vault for macOS (Mac Catalyst, same codebase as iOS)
# and open it. One command from the repo root:
#
#     sh scripts/build-macos.sh
#
# Output: build/PhotoVault.app  (also opened for you)
# Requires: Xcode 15+ on macOS 14+. No Apple Developer account needed
# for running on your own Mac (ad-hoc signing).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
sh ios/fetch-fonts.sh
rm -rf build/DerivedData build/PhotoVault.app
xcodebuild \
  -project ios/PhotoVault.xcodeproj \
  -scheme PhotoVault \
  -configuration Release \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
  build
APP="$(find build/DerivedData/Build/Products -maxdepth 2 -name 'PhotoVault.app' | head -1)"
[ -n "$APP" ] || { echo "build finished but PhotoVault.app not found"; exit 1; }
cp -R "$APP" build/PhotoVault.app
echo "Built: $ROOT/build/PhotoVault.app"
open build/PhotoVault.app
