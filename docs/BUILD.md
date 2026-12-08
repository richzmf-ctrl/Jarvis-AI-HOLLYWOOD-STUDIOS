# Building J.A.R.V.I.S. AI HOLLYWOOD STUDIOS V0.1.0

## Status of the IPA
**No `.ipa` was produced in this development session.** The work was done in a Linux container,
and iOS apps can only be compiled and signed on macOS with Xcode. The core engine (`JarvisCore`) and
the companion CLI were compiled and tested on Linux (Swift 6.0.3).

The iOS app sources in `App/Sources` have only been syntax-checked. Expect to fix a few compile errors
on the first Xcode build. An unsigned IPA cannot be installed on an iPhone.

## What you need
- A Mac with **Xcode 16** or newer. **Xcode 26** is needed to build in the on-device Apple Foundation Models
  language model; with older SDKs, that code is excluded by `#if canImport(FoundationModels)`.
- XcodeGen: `brew install xcodegen`.
- An Apple ID added in Xcode → Settings → Accounts.
  - A free Personal Team works, but its apps expire after 7 days.
  - A paid Developer Program team gives 1-year profiles.
- Your iPhone 16 Pro, connected by USB, with **Developer Mode** turned on (Settings → Privacy & Security → Developer Mode).

## Steps
```bash
git clone <this repo> && cd Jarvis-AI-HOLLYWOOD-STUDIOS
swift test                                   # 46 core tests; all should pass
cd App && xcodegen generate && open JarvisStudios.xcodeproj
```
1. In Xcode, select the **JarvisStudios** target, open **Signing & Capabilities** and pick your Team.
   - If the bundle ID `com.zmfhollywoodstudios.jarvis` is taken, change it to something unique.
2. Select your iPhone as the run destination and press **Run** (⌘R).
   - The first build resolves the local `JarvisCore` package; no internet is needed for that.
3. On the iPhone, trust the developer certificate: Settings → General → VPN & Device Management.

### Producing the IPA file
```bash
DEVELOPMENT_TEAM=YOURTEAMID scripts/build_ipa.sh
# → build/JARVIS_AI_HOLLYWOOD_STUDIOS_V0.1.0.ipa  (development-signed; installs on devices in your profile)
```
`UNSIGNED=1 scripts/build_ipa.sh` produces `…-UNSIGNED.ipa`. That file is only useful for re-signing with
your own certificate (for example, a third-party signing service). **It will not install as-is.**

## Companion computer (optional, Mac or Linux)
```bash
swift build -c release --product jarvis-cli   # needs ffmpeg/ffprobe on PATH for media steps
.build/release/jarvis-cli --help
```
On Linux without a native Swift toolchain, use the Docker wrapper:
`scripts/swift-docker.sh build` (image `jarvis-swift`, built from `swift:6.0-noble` plus sqlite and ffmpeg).

## Offline acceptance run
`scripts/run-acceptance.sh` builds the CLI and runs the 15-step production scenario inside Docker with
`--network none`. The output of the 2026-12-06 run is in `docs/test-logs/acceptance-2026-12-06.log`.
