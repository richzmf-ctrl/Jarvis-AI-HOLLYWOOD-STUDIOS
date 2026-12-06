# J.A.R.V.I.S. AI HOLLYWOOD STUDIOS — V0.1.0 "The Hollywood Genesis Update"
**ZMF Hollywood Studios** · founder, creator and owner: Zachary Froelicher

An offline-first, free, private film studio for iPhone 16 Pro:
- JARVIS turns text, voice, scripts, photos, video and audio into production jobs.
- Those jobs run on your own devices, without cloud AI, accounts, subscriptions or ads.

## Read first
| | |
|---|---|
| What works, what is partial, and what is missing | [`docs/FEATURE_STATUS.md`](docs/FEATURE_STATUS.md) |
| Real test output (46 unit tests and an offline acceptance run) | [`docs/TEST_RESULTS.md`](docs/TEST_RESULTS.md) |
| Building and signing the iPhone app or IPA (requires a Mac with Xcode) | [`docs/BUILD.md`](docs/BUILD.md) |
| Local AI models and offline installation | [`docs/MODELS.md`](docs/MODELS.md) |
| Architecture | [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) |
| License inventory | [`docs/LICENSES.md`](docs/LICENSES.md) |

> **No `.ipa` is included.** This release was developed on Linux, where iOS apps cannot be compiled or signed.
> The core engine is compiled and tested. The iOS app source is complete but has not yet been compiled in Xcode.
> Follow `docs/BUILD.md` on a Mac.

## Layout
```
Package.swift                 SwiftPM: JarvisCore library, jarvis-cli companion, tests
Sources/JarvisCore/           Platform-neutral engine (storage, jobs, forge, script, pipeline, timeline, privacy)
Sources/jarvis-cli/           Companion CLI (ffmpeg media back end)
App/                          iOS app (SwiftUI) + XcodeGen project.yml + ExportOptions.plist
Productions/SynchronisedMotion-UnderTheMistletoe/   Featured production workspace
Tests/JarvisCoreTests/        Unit tests + fixtures
scripts/                      Docker Swift wrapper, offline acceptance suite, IPA build script
docs/                         Status, build, models, licenses, architecture, test logs
```

## Quick start (companion or desktop)
```bash
swift test
swift run jarvis-cli template --owner BEAU      # installs the featured production
swift run jarvis-cli ask "JARVIS, begin production"
swift run jarvis-cli status
```
The `--owner` flag sets which character(s) you perform live. The default is BEAU, and it can be changed in the app under Settings → Owner.
