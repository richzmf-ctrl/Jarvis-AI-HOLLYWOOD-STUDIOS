# Architecture

```
┌──────────────────────────── iPhone (App/Sources, SwiftUI) ────────────────────────────┐
│  12 sections: JARVIS · Productions · Writers' Room · Digital Actors · Virtual Sets ·    │
│  Camera · VFX · Editing · Sound · Skill Forge · Exports · Settings                     │
│  AppModel ── owns every service; all data in Application Support/JarvisStudio          │
│  Apple layer: CameraController (AVCapture) · JarvisVideoCompositor (Vision + Core      │
│  Image) · TimelineRenderer (AVMutableComposition A/B tracks) · FoundationModelsLLM ·   │
│  SpeechInput (on-device) · VoiceSynth · PDFKitExtractor · HardwareMonitor              │
└───────────────────────────────┬────────────────────────────────────────────────────────┘
                                │ links the JarvisCore library (pure Swift, Linux-tested)
┌───────────────────────────────▼──────────────── JarvisCore ────────────────────────────┐
│ Storage     ProjectStore: SQLite/WAL, JSON records + history, immutable sources        │
│ Jobs        JobQueue: persistent, checkpointed, heartbeat, crash recovery, needsUser   │
│ Intelligence IntentRouter (rules) → LocalLanguageModel (on-device / companion)        │
│             JarvisAssistant: intent → capability analysis → forge execution            │
│ SkillForge  Library (semver, deps, hardware, tests, perf, rollback), workflow search   │
│ Script      Fountain, EPUB/DOCX/TXT import, SceneBreakdown, Adaptation + CanonLock     │
│ Production  18-step ProductionPipeline, ShotList, Scheduler, QC, Dashboard, template  │
│ Timeline    Non-linear editor, FirstCutAssembler, ExportSettings (honest), RenderPkg   │
│ Compositing Reference compositor (chroma, matte, look-match, shadow, snow)             │
│ Privacy     NetworkGate: airplane default, private companion, authorised downloads     │
│ Models      HardwareProfile, ECO/STUDIO/CINEMATIC, ModelRegistry (SHA-verified)        │
└───────────────────────────────┬────────────────────────────────────────────────────────┘
                                │ same database format + RenderPackage "jarvis.render/1"
┌───────────────────────────────▼──── Companion (optional, owner's own computer) ────────┐
│ jarvis-cli: every pipeline command; ffmpeg-backed probe / composite / render           │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

## Key design rules
- **Platform-neutral core.**
  - Media operations are optional closures in `MediaServices`.
  - The iPhone supplies AVFoundation/Vision versions; the companion supplies ffmpeg versions.
  - If a closure is missing, the pipeline step returns `needsUser` with instructions. It never returns a fake result.
- **Persistent production jobs.**
  - Every step of every job runs inside `JobQueue`, which commits a checkpoint after each step.
  - On launch, jobs whose heartbeat has stopped are marked `interrupted` and resumed from their last completed step.
- **Skill Forge and iOS code signing.**
  - On the device, the forge only composes *declarative workflows* from signed native tools.
  - A capability that no composition can provide becomes a `sourceProposal` with status `requiresSignedBuild`. It is never executed until it has been compiled through Xcode.
- **Canon preservation.**
  - Source documents are immutable: SQLite triggers abort UPDATE and DELETE.
  - Adaptations are separate projects with `parentProjectID`.
  - Creative proposals are screened by `CanonLock` before they are accepted.
- **Honest labelling.** Unknown or lower source resolution is never labelled native. Missing AI capabilities are listed by name, with alternatives.

## The 18-step pipeline ("JARVIS — BEGIN PRODUCTION")
1. Analyse the source
2. Canon report
3. Breakdown
4. Characters and digital-actor specs
5. Locations and virtual sets
6. Shot list
7. Schedule
8. Recording plan
9. Live-action takes (needs user)
10. Co-star layers (needs user or a renderer)
11. Segmentation and mattes
12. Compositing
13. VFX
14. First-cut assembly
15. Mix
16. QC
17. Cut approval (needs user)
18. Export
