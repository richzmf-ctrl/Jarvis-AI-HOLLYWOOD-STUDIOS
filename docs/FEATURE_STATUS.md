# Feature status — J.A.R.V.I.S. AI HOLLYWOOD STUDIOS V0.1.0 "The Hollywood Genesis Update"

The status labels have strict meanings:

| Label | Meaning |
|---|---|
| **WORKING** | Implemented and exercised by an automated test or by the offline acceptance run in this repository (see `docs/TEST_RESULTS.md`). |
| **PARTIAL** | Core logic is WORKING. The iOS-native layer is written but has **not been compiled** yet: this build environment is Linux with no Xcode. It must be built and tried on an iPhone before it can be called WORKING. |
| **EXPERIMENTAL** | Code exists, but it has not been tested end-to-end against real hardware or a real server. |
| **NOT IMPLEMENTED** | Not present. JARVIS reports the gap and offers alternatives rather than faking output. |

> **Important:** none of the iOS app code (`App/Sources`, 29 Swift files) has been compiled against the iOS SDK.
> Every file parses with Swift 6.0.3 (`swiftc -parse`), but type-checking needs Xcode.
> Expect a short round of compile fixes on the first Xcode build. No `.ipa` was produced; see `docs/BUILD.md`.

## Platform & privacy
| Feature | Status | Evidence / notes |
|---|---|---|
| Local project database (SQLite, WAL, history of every record) | WORKING | StorageTests; acceptance step 1 reopens it in a new process |
| Immutable source documents (DB triggers block UPDATE/DELETE) | WORKING | StorageTests `testSourceDocumentsAreImmutable` |
| Offline operation | WORKING | Acceptance runs in Docker `--network none` (loopback only, no DNS) |
| NetworkGate: airplane mode by default, private-host companion only, explicit download authorisation, audit log | WORKING | PlatformTests; acceptance step 14 (cloud AI host denied, 0 external requests) |
| No silent cloud fallback | WORKING | Missing capabilities are reported with alternatives (acceptance step 3) |
| Crash-safe jobs: pause, resume, cancel, retry, checkpoints, progress, events, manual intervention | WORKING | JobQueueTests; acceptance step 12 (`kill -9` mid-job → recovered → completed, attempts=2) |
| Background backup (`VACUUM INTO`), excluded from iCloud backup | PARTIAL | `backup(to:)` is tested; the iOS lifecycle hook is uncompiled |
| Hardware detector and ECO / STUDIO / CINEMATIC with thermal and low-power downgrade | PARTIAL | `HardwareProfile` / `effectiveMode` are tested; `HardwareMonitor` (UIKit) is uncompiled |

## JARVIS core & intelligence
| Feature | Status | Evidence / notes |
|---|---|---|
| Text commands → production intents (rules engine) | WORKING | IntelligenceTests; acceptance steps 3 and 5 |
| Intents classified by a local LLM when the rules don't match | PARTIAL | The logic is tested with a stub model. The Apple Foundation Models adapter (iOS 26, Apple Intelligence devices) is uncompiled. |
| Companion LLM (OpenAI-compatible server on the owner's own computer, private network only) | EXPERIMENTAL | The client and its gating are written; it has not been run against a real llama.cpp server |
| Voice input (on-device `SFSpeechRecognizer`, `requiresOnDeviceRecognition`) | PARTIAL | Uncompiled |
| Photo, video, script and audio inputs | PARTIAL | Importers for EPUB, DOCX, Fountain and TXT are WORKING. PDF uses PDFKit (uncompiled). Media import goes through PhotosPicker and Files (uncompiled). |
| Bundled llama.cpp (GGUF) on-device runtime | NOT IMPLEMENTED | Catalogue entries and SHA-verified file import exist, but no llama.cpp package is linked in V0.1.0 |
| Scene-by-scene AI screenplay drafting | NOT IMPLEMENTED without a local LLM | JARVIS stops at the adaptation plan and says so (acceptance step 3) |

## Infinity Skill Forge
| Feature | Status | Evidence / notes |
|---|---|---|
| Understand the request → identify required capabilities → search the library → find what is missing | WORKING | SkillForgeTests; acceptance steps 3 and 13 |
| Design a workflow by search over typed tool inputs and outputs | WORKING | Synthesised `script.parse → text.extractDialogue → subtitle.srtFromDialogue` |
| Validation tests with real fixtures and recorded performance history | WORKING | Acceptance step 13 (PASS, 2.69 ms) |
| Owner approval → register → resume the original task | WORKING | 42 subtitle cues generated after approval |
| Versioning, dependencies, hardware requirements, rollback | WORKING | SkillForgeTests `testVersioningAndRollback` |
| New native code | WORKING as a proposal only | Saved as `requiresSignedBuild` with a Swift scaffold and never executed on the device, as iOS code-signing requires |
| Skill Forge screen | PARTIAL | Uncompiled |

## Screenplay & adaptation studio
| Feature | Status | Evidence / notes |
|---|---|---|
| Import EPUB, DOCX, TXT and Fountain | WORKING | ScriptTests; acceptance step 2 |
| Import PDF | PARTIAL | PDFKit extractor is uncompiled; the protocol is tested with a stub |
| Fountain parse and write round trip | WORKING | ScriptTests |
| Adaptation modes (faithful, feature, TV, Christmas, modern, genre, alternate universe, sequel, prequel, spin-off) and act planning | WORKING | ScriptTests; acceptance step 3 |
| CANON LOCK: locked elements, verification against the source, clause-aware screening of proposed changes, canon report | WORKING | CanonTemplateTests; acceptance steps 1 and 2 |
| Original source never overwritten; derived projects link to their parent | WORKING | The parent TV project is left untouched (acceptance step 1) |
| Scene breakdown (cast, locations, props, wardrobe, VFX, beats, page eighths, live versus digital) | WORKING | Acceptance step 4 |
| Writers' Room screen | PARTIAL | Uncompiled |

## Featured production — *Synchronised Motion: Under the Mistletoe*
| Asset | Status | Notes |
|---|---|---|
| Separate holiday-feature project derived from the unchanged TV adaptation | WORKING | Template install is tested |
| 12 locked canon elements and 7 screened creative proposals (holiday elements marked as creative additions) | WORKING | |
| Adaptation analysis, canon report, treatment (29 beats), character bios and digital-actor specs, departments (wardrobe, locations, swimming plans, recording and co-star instructions), music and marketing (soundtrack, poster, teaser and trailer plans), production timeline | WORKING (documents) | `Productions/SynchronisedMotion-UnderTheMistletoe/` |
| Screenplay | PARTIAL | Act One only (9 scenes). The full 90–105 minute script is not yet written. |
| Shot lists and schedule | WORKING | Generated by the pipeline from the screenplay |
| Poster, teaser and trailer media files | NOT IMPLEMENTED | Briefs and shot plans only; no image or video generator is installed |

## Digital Actor Factory
| Feature | Status | Notes |
|---|---|---|
| Actor profiles with consent and licensing records; validation blocks use without consent | WORKING | Core tests |
| Actor editor (reference photos, voice sample of 30 s or less) | PARTIAL | Uncompiled |
| Photoreal digital-actor rendering, lip sync, voice cloning | NOT IMPLEMENTED | Reported as missing `actor.render`. Alternatives: a practical stand-in, imported pre-rendered co-star clips, or a companion renderer |

## Live-action hybrid workflow (stages A–E)
| Stage | Status | Notes |
|---|---|---|
| A. Pre-filming analysis (shots, co-star markers, eye-lines, schedule) | WORKING | Pipeline steps 1–8 |
| B. Camera: slate, teleprompter, co-star markers, eye-lines, countdown, exposure, focus lock, audio meter, rehearsal with a synthetic co-star voice | PARTIAL | `CameraStudioView` / `CameraController` are uncompiled |
| C. Footage analysis (probe, take logging, best-take selection) | WORKING | Acceptance step 6 (ffmpeg probe on the companion) |
| D. Digital co-star compositing over virtual-set plates (chroma or person segmentation, despill, look match, contact shadow, snow) | WORKING on the companion and in the Swift reference compositor; PARTIAL on iPhone | Acceptance steps 8 and 11 were visually verified. The iOS Vision / Core Image compositor is uncompiled. |
| E. Cinematic finishing (grade look-match, mix, titles, subtitles) | WORKING on the companion; PARTIAL on iPhone | |

## Virtual sets, editing, sound, export
| Feature | Status | Notes |
|---|---|---|
| Virtual sets with plates per variant (day, night, Christmas, snow) | WORKING (core) / PARTIAL (screen) | |
| NLE: tracks, insert, ripple, trim, split, move, delete, transitions, titles, subtitles, volume, undo and redo, version history | WORKING | TimelineTests; acceptance step 9 |
| First-cut assembly (circled, then rating, then latest take) | WORKING | |
| Export 720p / 1080p / 4K in H.264 / HEVC (companion ffmpeg) | WORKING | Acceptance step 10: ffprobe plus a full decode |
| Export in ProRes | PARTIAL | AVFoundation presets are written but uncompiled; companion ProRes is untested |
| Export on iPhone through AVFoundation (A/B tracks for exact dissolves, audio mix, titles) | PARTIAL | Uncompiled |
| Honest resolution labels (upscaled or unverified sources are never labelled native) | WORKING | Acceptance step 10: "1080p (upscaled from 720p — not native)" |
| Music generation | NOT IMPLEMENTED | Import owned or licensed music instead |

## UI
| Feature | Status | Notes |
|---|---|---|
| JARVIS theme (black and midnight blue, electric blue, animated core), 12 sections, dashboard with measured progress | PARTIAL | The dashboard computation is WORKING (acceptance step 15); the SwiftUI screens are uncompiled |

## Not in V0.1.0
- Text-to-video and image generation (the poster, for example).
- Depth-based relighting: a Depth Anything V2 entry is in the catalogue, but no inference is wired up.
- 3D virtual sets.
- Companion HTTP render server: the companion is the `jarvis-cli` command line, run by the owner.
- 30 departments: they exist as planning documents and pipeline steps, not as 30 separate tools.
