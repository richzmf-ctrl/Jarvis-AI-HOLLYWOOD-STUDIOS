#!/usr/bin/env bash
# Packages Payload/<App>.app into the IPA and verifies bundle metadata, architecture and resources.
set -euo pipefail
APP=$(find build/dd/Build/Products/Release-iphoneos -maxdepth 1 -name "*.app" | head -1)
[[ -d "$APP" ]] || { echo "::error::No .app produced"; exit 1; }
rm -rf build/Payload && mkdir -p build/Payload && cp -R "$APP" build/Payload/
(cd build && rm -f "$IPA_NAME" && zip -qry "$IPA_NAME" Payload)
PLIST="$APP/Info.plist"
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST")
{
  echo "IPA: $IPA_NAME"
  echo "Size: $(du -h "build/$IPA_NAME" | cut -f1)"
  echo "SHA-256: $(shasum -a 256 "build/$IPA_NAME" | cut -d' ' -f1)"
  for k in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion CFBundleDisplayName MinimumOSVersion DTSDKName DTXcode; do
    echo "$k: $(/usr/libexec/PlistBuddy -c "Print :$k" "$PLIST" 2>/dev/null || echo '?')"
  done
  echo "Executable: $EXE"
  echo "Architectures: $(lipo -archs "$APP/$EXE")"
  echo "Mach-O: $(file -b "$APP/$EXE")"
  echo "Bundled production resources: $(ls "$APP/SynchronisedMotion-UnderTheMistletoe" 2>/dev/null | wc -l | tr -d ' ') files"
  echo "Home Screen icon: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName' "$PLIST" 2>/dev/null || echo MISSING) (Assets.car: $([[ -f "$APP/Assets.car" ]] && echo present || echo missing); icon PNGs: $(ls "$APP" | grep -c '^AppIcon.*\.png$' || true))"
  echo "Code signature: $(codesign -dv "$APP" 2>&1 | head -1 || true)"
  echo "Signed: NO — must be signed (e.g. Signulous) before it can be installed."
} | tee build/verify.txt
lipo -archs "$APP/$EXE" | grep -q arm64 || { echo "::error::executable is not arm64"; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")" == "com.zmf.jarvis.hollywoodstudios" ]] || { echo "::error::unexpected bundle id"; exit 1; }
[[ -d "$APP/SynchronisedMotion-UnderTheMistletoe" ]] || { echo "::error::production resources missing"; exit 1; }
[[ -f "$APP/Assets.car" ]] && /usr/libexec/PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName' "$PLIST" >/dev/null 2>&1 || { echo "::error::app icon missing"; exit 1; }
unzip -l "build/$IPA_NAME" | grep -q "Payload/.*\.app/Info.plist" || { echo "::error::IPA layout invalid"; exit 1; }
cat > build/release-notes.md <<NOTES
**UNSIGNED development build** of ZMF Hollywood Studios V${APP_VERSION}, compiled by GitHub Actions on macOS from commit ${GITHUB_SHA:-local}.

It will not install until it is signed. To install with Signulous: download **${IPA_NAME}** below, then in Signulous choose *Upload App* (IPA Library), sign it with your registered device certificate, and install.

Not yet verified on a physical iPhone. Feature status: see docs/V0.3.0_STATUS.md in the repository.

\`\`\`
$(cat build/verify.txt)
\`\`\`
NOTES
