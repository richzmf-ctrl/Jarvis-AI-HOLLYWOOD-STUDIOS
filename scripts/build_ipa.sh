#!/usr/bin/env bash
# Builds JARVIS_AI_HOLLYWOOD_STUDIOS_V0.1.0.ipa on macOS with Xcode 16+ (Xcode 26 to enable the
# on-device Apple Foundation Models language model). Requires: brew install xcodegen
# Usage: DEVELOPMENT_TEAM=ABCDE12345 scripts/build_ipa.sh            (signed, development)
#        UNSIGNED=1 scripts/build_ipa.sh                              (unsigned — for re-signing with your own certificate;
#                                                                      an unsigned IPA will NOT install as-is)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
OUT="$ROOT/build"
NAME=JARVIS_AI_HOLLYWOOD_STUDIOS_V0.1.0
[[ "$(uname)" == "Darwin" ]] || { echo "This script must run on macOS with Xcode." >&2; exit 1; }
command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 1; }

echo "== 1. Core tests (swift test)"
swift test

echo "== 2. Generate Xcode project"
(cd App && xcodegen generate)

mkdir -p "$OUT"
if [[ "${UNSIGNED:-0}" == "1" ]]; then
  echo "== 3. Build unsigned (Release, iphoneos)"
  xcodebuild -project App/JarvisStudios.xcodeproj -scheme JarvisStudios -configuration Release -sdk iphoneos \
    -derivedDataPath "$OUT/dd" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
  APP=$(find "$OUT/dd/Build/Products/Release-iphoneos" -maxdepth 1 -name "*.app" | head -1)
  rm -rf "$OUT/Payload" && mkdir -p "$OUT/Payload" && cp -R "$APP" "$OUT/Payload/"
  (cd "$OUT" && rm -f "$NAME-UNSIGNED.ipa" && zip -qry "$NAME-UNSIGNED.ipa" Payload)
  echo "Built $OUT/$NAME-UNSIGNED.ipa — UNSIGNED: it must be signed (Xcode, or a signing service using your own certificate) before it can be installed."
else
  : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple Developer Team ID}"
  echo "== 3. Archive (signed with team $DEVELOPMENT_TEAM)"
  xcodebuild -project App/JarvisStudios.xcodeproj -scheme JarvisStudios -configuration Release -sdk iphoneos \
    -archivePath "$OUT/$NAME.xcarchive" -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" archive
  echo "== 4. Export IPA"
  xcodebuild -exportArchive -archivePath "$OUT/$NAME.xcarchive" -exportOptionsPlist App/ExportOptions.plist \
    -exportPath "$OUT/export" -allowProvisioningUpdates
  mv "$OUT/export/"*.ipa "$OUT/$NAME.ipa"
  echo "Built $OUT/$NAME.ipa (development-signed for devices in team $DEVELOPMENT_TEAM's provisioning profile)."
fi
shasum -a 256 "$OUT"/*.ipa
