#!/usr/bin/env bash
# Release build for generic arm64 iOS device with code signing disabled.
set -uo pipefail
mkdir -p build
xcodebuild -project App/JarvisStudios.xcodeproj -scheme JarvisStudios -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/dd \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build > build/xcodebuild.log 2>&1
STATUS=$?
grep -E "error:|fatal error" build/xcodebuild.log | sort -u > build/errors.txt || true
if [[ $STATUS -ne 0 ]]; then
  echo "xcodebuild failed ($STATUS). Errors:"
  head -150 build/errors.txt
  # Surface errors as annotations (readable from the checks API).
  head -40 build/errors.txt | while IFS= read -r line; do
    f=$(echo "$line" | cut -d: -f1); l=$(echo "$line" | cut -d: -f2)
    echo "::error file=${f#$GITHUB_WORKSPACE/},line=${l}::${line#*error: }"
  done
  tail -60 build/xcodebuild.log
  exit $STATUS
fi
echo "Build succeeded."
