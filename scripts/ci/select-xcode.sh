#!/usr/bin/env bash
# Picks the newest installed Xcode on the runner and prints the SDK versions for the log.
set -euo pipefail
ls -d /Applications/Xcode*.app || true
XC=$(ls -d /Applications/Xcode_*.app 2>/dev/null | sort -V | tail -1)
[[ -n "${XC:-}" ]] && sudo xcode-select -s "$XC/Contents/Developer"
xcodebuild -version
xcodebuild -showsdks | grep -i iphoneos || true
swift --version
