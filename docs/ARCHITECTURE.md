# Architecture

```
ZMFStudios/
  App/            App entry, tab navigation (Studio · Talent · Create · Library · ZMF+)
  Theme/          Cinematic black / champagne gold design system, haptics
  Models/         SwiftData schema (VersionedSchema + migration plan), career maths, skills
  Services/
    AI/           LanguageEngine (Apple on-device FM | rule-based), DiffusionImageEngine (Core ML),
                  ModelRegistry (manifests + truthful capability report), DeviceMonitor (thermal/memory/storage)
    Book/         BookImporter (PDF/OCR, EPUB, TXT, Fountain), BookAnalyzer (hierarchical), TextUtils
    Production/   JarvisDirector, ScreenplayPipeline, TemplateWriter, ShotPlanner, CastingDirector,
                  ContinuitySupervisor, ConsentGuard, CareerEngine, ReleasePackager, BackupService, DemoContent
    Media/        MediaStore (sandbox, data protection), QualityAnalyzer (Vision), VideoComposer (AVFoundation),
                  TitleRenderer (titles, credits, motion previews, posters), CutAssembler, TrailerDirector, AudioServices
  Views/          SwiftUI screens per department
ZMFStudiosTests/  XCTest unit + integration tests (run in the iOS Simulator on GitHub Actions)
```

## Key principles
- **One heavy job at a time.** `JarvisDirector` serialises model work; the diffusion pipeline loads with `reduceMemory` and can be unloaded.
- **Checkpoints.** `RenderJob` records the completed pipeline stage; each written scene is saved immediately. Jobs left running when the app is killed become *Interrupted* on next launch and resume from the checkpoint (TEST 20).
- **Separate ledgers.** Career XP (`careerXP`, `skillXP`, `CareerEvent`) vs. measured quality (`QualityReport` on each `Take`). The UI shows them separately and nothing converts one into the other (TEST 15).
- **Truthful media kinds.** `TakeMediaKind` distinguishes filmed/imported/transformed live action from generated stills, motion previews and storyboards. `CutAssembler` counts them, and the final cut is only *complete* when every shot is approved live-action footage.
- **Consent enforcement.** `ConsentGuard` is checked by casting, image generation, voice/table read, export and release packaging. Revocation blocks future use and can delete source media (TEST 23).
- **Privacy.** No networking code (enforced in CI by `scripts/privacy_check.sh`), CloudKit disabled, files written with iOS Data Protection.
- **Migrations.** `SchemaV1` + `ZMFMigrationPlan`; future versions add schemas and stages so actors, careers and productions survive updates. Dictionaries are stored as JSON blobs so new skills never reset data.

## Production hierarchy
Studio → Production → (Season) → Episode → Scene → Shot → Take. Feature/short/trailer productions use a single Episode as "the film".
