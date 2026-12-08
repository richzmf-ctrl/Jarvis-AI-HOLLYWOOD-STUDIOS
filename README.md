# ZMF Hollywood Studios — V0.1.0 "The Rise of Hollywood"

A native iOS (SwiftUI) app for iPhone 16 Pro: an on-device Hollywood production studio and digital-actor career simulator.
Everything runs **locally on the iPhone** — no accounts, no credits, no subscriptions, no cloud inference, no networking code.

> **Honest capability statement.** The reference trailer you supplied (*Synchronised Motion*) was made with data-centre
> video-generation models. **No model can generate photorealistic video of that quality on an iPhone today**, and this app
> does not pretend to. ZMF Studios does the rest of the production for real — writing, breakdown, casting, shot planning,
> storyboards (with an imported image model), measurement, editing, grading, mixing, titles, trailers, posters, release —
> and builds the **Final Cut** from live-action footage you film with the iPhone camera or import. Shots without footage are shown as
> clearly labelled motion previews or "not yet filmed" slates, and the final cut's status says exactly how complete it is.

## Get the IPA (GitHub only)

1. Open the repository's **Actions** tab → **Build ZMF Studios IPA** → the latest green run.
2. Download the **ZMFStudios-IPA** artifact (a zip containing `ZMFStudios-0.1.0-<build>-unsigned.ipa`).
3. Sign & install it with your signing service (e.g. Signulous) — see [docs/INSTALL.md](docs/INSTALL.md).

To get a permanent download on the Releases page, push a tag (`git tag v0.1.0 && git push origin v0.1.0`) or run the
workflow manually with **publish_release** ticked.

The IPA is **unsigned**: GitHub cannot sign it for you without your Apple certificate. Signing is a separate,
user-provided step and is the only external cost (your signing service or a $99/yr Apple Developer account).

## What's inside

| Area | What it really does on-device |
|---|---|
| **J.A.R.V.I.S. director** | Deterministic 9-stage pipeline (source analysis → outline → acts → episodes → scene list → screenplay → continuity → runtime → approval), checkpointed per scene, resumable after interruption, thermal-gated, one model loaded at a time. Natural-language director notes edit only the targeted shot. |
| **Language model** | Apple's on-device Foundation Model (iOS 26 Apple Intelligence; iPhone 16 Pro supported). If unavailable, a clearly labelled *rule-based* Structured Draft Engine builds skeletons — it is not presented as AI writing. |
| **Book-to-screen** | PDF (PDFKit + Vision OCR for scanned pages), DRM-free EPUB (refuses DRM), TXT, Fountain. Reads every chapter; hierarchical chapter → part → book summaries so nothing is ever loaded into one prompt; NaturalLanguage entity extraction for characters, relationships, locations; themes, timeline, dialogue references. |
| **Screenplays** | Professional Fountain format, scene numbering, content-based runtime estimation (dialogue/action word rates, beats, transitions). Scripts below 90 % of target runtime are flagged, never labelled complete. Every revision saved; export `.fountain`. |
| **Talent Agency** | Unlimited actors; Original / Photo-to-Actor / Draw-Your-Actor; Digital Actor Passport; consent records enforced at casting, generation, voice and export; revocation with optional deletion of source media. Actors and characters are separate entities. |
| **Career simulation** | 15 extensible skills (Lv 1–100), 11 career ranks, studio ranks, XP only from approved performances (casting alone earns nothing). **Measured quality (Vision) is stored separately from XP** and is never boosted by it. |
| **Actor Evolution Engine** | Approved rehearsal frames become new identity references; Prompt DNA; pronunciation dictionaries; identity-drift detection via Vision feature-prints. No fake fine-tuning. |
| **Voice Laboratory** | Recording, import, SNR/level/clipping analysis, non-destructive clean & trim, on-device-only transcription, 10 sample categories, coverage-based voice ranks, offline table reads with iOS voices. Voice cloning is *not* claimed. |
| **Image generation** | Apple's Core ML Stable Diffusion pipeline (Neural Engine) with a user-imported model: headshots, candidates from drawings/photos (img2img), storyboards, location references, poster key art. |
| **Film studio** | Studio → Production → Season → Episode → Scene → Shot → Take, 12 shot types, lens, lighting, wardrobe, seeds, quality reports, approval. Swimming scenes get special coverage and are flagged as demanding. |
| **Post-production** | AVFoundation non-destructive timeline, trims, reorder, dip-to-black, Core Image grading presets, `.cube` LUTs, 2.39:1 letterboxing, burnt-in subtitles, music/ambience ducking under dialogue, titles and credits rendered on-device, 720p/1080p/4K export with upscaling labelled. |
| **Audio** | Procedural ambience/foley generator (rain, wind, pool hall, water, crowd, traffic, footsteps, door, room tone, Christmas bells), licensed-music import. No fake AI music. |
| **ZMF+** | Private offline streaming UI: hero, shelves, continue watching, watchlist, trailers, cast, behind-the-scenes, AVPlayer playback. |
| **Release** | Automatic trailer director, poster studio, blooper reel, director's cuts, release package zip (film, trailer, poster, SRT, screenplay, cast list, metadata). |

Full architecture: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · Models & licences: [docs/MODELS_AND_LICENSES.md](docs/MODELS_AND_LICENSES.md) ·
Acceptance tests: [docs/ACCEPTANCE_TESTS.md](docs/ACCEPTANCE_TESTS.md) · Device testing: [docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md)

## Build locally (optional, needs a Mac)

```bash
brew install xcodegen
xcodegen generate
open ZMFStudios.xcodeproj   # Xcode 26 recommended (Xcode 16 builds without the Foundation Model engine)
```
