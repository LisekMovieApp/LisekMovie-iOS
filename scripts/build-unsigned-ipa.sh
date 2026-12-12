#!/usr/bin/env bash
# Builds an unsigned Release .ipa into dist/$1 (default LisekMovie-unsigned.ipa).
# Sideloadly / AltStore sign it with the user's own Apple ID when installing.
# Needs macOS with Xcode and an existing LisekMovie.xcodeproj (xcodegen generate).
set -euo pipefail
name="${1:-LisekMovie-unsigned.ipa}"
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
rm -rf build/device dist/Payload
mkdir -p dist build
set -o pipefail
xcodebuild build \
  -project LisekMovie.xcodeproj -scheme LisekMovie -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/device \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  | tee build/device.log | grep -E "error:|warning:|BUILD" || true
app="build/device/Build/Products/Release-iphoneos/LisekMovie.app"
test -d "$app" || { echo "build failed: $app not found"; tail -50 build/device.log; exit 1; }
mkdir -p dist/Payload
cp -R "$app" dist/Payload/
(cd dist && rm -f "$name" && zip -qry "$name" Payload && rm -rf Payload)
ls -l "dist/$name"
