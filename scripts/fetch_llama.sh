#!/usr/bin/env bash
# Downloads the prebuilt llama.cpp XCFramework (MIT) used to run the built-in language model on the iPhone GPU.
# Runs on the GitHub Actions runner before XcodeGen. Pinned to a release whose C API the app is written against.
set -euo pipefail
TAG="${LLAMA_TAG:-b6500}"
DEST="Vendor"
if [ -d "$DEST/llama.xcframework" ] && [ -f "$DEST/.llama-tag" ] && [ "$(cat "$DEST/.llama-tag")" = "$TAG" ]; then
  echo "llama.xcframework $TAG already present"; exit 0
fi
rm -rf "$DEST/llama.xcframework" && mkdir -p "$DEST"
WORK="$(mktemp -d)"
curl -fSL --retry 4 -o "$WORK/llama.zip" "https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-xcframework.zip"
unzip -q "$WORK/llama.zip" -d "$WORK/x"
SRC=$(find "$WORK/x" -type d -name llama.xcframework | head -1)
[ -n "$SRC" ] || { echo "::error::llama.xcframework not found in the release zip"; exit 1; }
# Keep only the iOS slices (device + simulator) to keep the IPA small.
mkdir -p "$DEST/llama.xcframework"
cp "$SRC/Info.plist" "$DEST/llama.xcframework/"
for d in "$SRC"/ios-*; do cp -R "$d" "$DEST/llama.xcframework/"; done
python3 - "$DEST/llama.xcframework/Info.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
d = plistlib.load(open(p, 'rb'))
d['AvailableLibraries'] = [l for l in d['AvailableLibraries'] if l.get('SupportedPlatform') == 'ios']
plistlib.dump(d, open(p, 'wb'))
print("slices:", [l['LibraryIdentifier'] for l in d['AvailableLibraries']])
PY
echo "$TAG" > "$DEST/.llama-tag"
rm -rf "$WORK"
ls "$DEST/llama.xcframework"
