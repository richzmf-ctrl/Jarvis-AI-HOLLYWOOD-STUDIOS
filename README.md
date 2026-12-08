# ZMF Hollywood Studios — V0.2.0

A native iOS (SwiftUI) app for iPhone 16 Pro: an on-device Hollywood production studio and digital-actor career simulator.
Everything runs **locally on the iPhone** — no accounts, no credits, no subscriptions, no cloud inference, no networking code.

> **Honest capability statement.** The reference trailer you supplied (*Synchronised Motion*) was made with data-centre
> video-generation models. **No model can generate photorealistic video of that quality on an iPhone today**, and this app
> does not pretend to. ZMF Studios does the rest of the production for real — writing, breakdown, casting, shot planning,
> storyboards (with the bundled image model), measurement, editing, grading, mixing, titles, trailers, posters, release.
> Shots are covered by **live-action footage** you film or import, or by the **Virtual Production** stage, which films
> each shot with its cast characters on generated or CGI sets with VFX, SFX and dialogue. These are real video renders,
> but stylised 2.5D/CGI, and they're labelled "Virtual Production Render" everywhere. The final cut's status says exactly
> how many shots are live action, how many are rendered, and how many are still missing.

## AI that ships inside the IPA (free forever, offline)

| Bundled model | Runs on | Does |
|---|---|---|
| Core ML **Stable Diffusion** (Apple conversion, split-einsum) | Neural Engine | Actor headshots, storyboards, posters |
| **Pocket TTS** (Kyutai, CC-BY-4.0) on **sherpa-onnx** | CPU | **Voice cloning** from an actor's authorised 5–15 s sample |
| **Qwen3 4B Instruct** (GGUF Q4_K_M, Apache-2.0) on **llama.cpp** | GPU (Metal) | Reads development plans and books, writes full screenplays, designs shots, VFX and SFX |
| Apple Foundation Model | built into iOS 26 | Backup writer if the bundled model can't load |

The models are downloaded by GitHub Actions while building and copied into `ZMFStudios.app/BundledModels/`; the app itself
never connects to the internet. Expect an IPA of roughly 3.5–4 GB.

## New in V0.2.0

- **Autopilot** (Create tab): upload your *production development plan* and J.A.R.V.I.S. makes the production: reads the plan →
  writes the screenplay → casts the characters (creating fictional actors and headshots when needed) → storyboards every shot
  from `@character` prompts → designs VFX, SFX, CGI sets, camera, ambience and grade per shot (inventing new synthesised
  sounds and particle effects when the library lacks one) → films every scene with cloned voices → edits and exports the
  final cut. It stops for **your approval** after the brief, screenplay, cast, storyboards/effects and final cut; "Redo"
  takes notes. Nothing is published without approval, and adaptations without recorded rights stay private.
- **A real bundled screenwriter**: V0.1.0 needed Apple Intelligence (iOS 26); without it the screenplay was the rule-based
  template. V0.2.0 ships its own language model, so the AI writes the screenplay on any iOS 18 iPhone 16 Pro.
- **Uploads that work**: PDF, EPUB (zip *or* folder), Word .docx, RTF/RTFD, OpenDocument .odt, TXT, Markdown, HTML and
  Fountain, through a picker that copies files from iCloud Drive and other providers first. You can also share a file to
  ZMF Studios from any app ("Open in…").
- **Automated Text → Video / Image → Video** in the Film tab: "J.A.R.V.I.S. directs it" writes `@Name: line` dialogue and
  designs the effects before filming. In productions, cast-less storyboard frames are filmed image → video; shots with
  characters use the actors' performers (so faces and lip movement stay consistent).

## Get the IPA (GitHub only)

1. Open the repository's **Actions** tab → **Build ZMF Studios IPA** → the latest green run.
2. Download the **ZMFStudios-IPA** artifact (a zip containing `ZMFStudios-0.2.0-<build>-unsigned.ipa`).
3. Sign & install it with your signing service (e.g. Signulous) — see [docs/INSTALL.md](docs/INSTALL.md).

To get a permanent download on the Releases page, push a tag (`git tag v0.2.0 && git push origin v0.2.0`) or run the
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
| **Demo cast** | Ten original fictional actors (Kai Wrenfield, Theo Ashgrove, Marcus Delacroix-Vale, Dorian Okafor-Reyes, Ezra Thornquist, Imani Solberg, Juniper Hale, Selene Marchetti-Vos, Lark Benedetti, Noor Valcourt) with fixed seeds, prompt DNA and synthetic reference voices so they look and sound the same in every production. Your own actors live alongside them. |
| **Character billing** | Inside a production everyone is called by their **character** name (scripts, shots, subtitles, table reads, ZMF+). Actor names appear only in casting and credits ("Beau — Kai Wrenfield"). |
| **Infinite Omniverse** | Every production gets a permanent ID and a place in the ZMF Cinematic Universe: founding universes U-001…U-006, Phase 0 — Origins (Synchronised Motion S1), hidden Earth Prime convergence, automatic A–E registration with internal vs audience-revealed connection plans, unlimited phases & sagas, WorldTreeDNA genealogy, continuity checks before every screenplay approval, documented canon revisions and alternate timelines, slate with release/chronological/per-universe watch orders and an interactive map with classified nodes. Third-party crossovers (MCU, Once Upon a Time) are tracked for private use only and can't be exported. |
| **Autonomous Studio** | Optional. J.A.R.V.I.S. does the following on its own: develops ideas; casts (fictional or consenting actors only); writes; checks canon; schedules; storyboards; films virtual-production renders; makes posters; plans sequels and phases. It has storage, production, quality, charging and pause controls, a resumable queue and iOS background processing. It never invents live-action footage and never publishes. |
| **Talent Agency** | Unlimited actors; Original / Photo-to-Actor / Draw-Your-Actor; Digital Actor Passport; consent records enforced at casting, generation, voice and export; revocation with optional deletion of source media. Actors and characters are separate entities. |
| **Career simulation** | 15 extensible skills (Lv 1–100), 11 career ranks, studio ranks, XP only from approved performances (casting alone earns nothing). **Measured quality (Vision) is stored separately from XP** and is never boosted by it. |
| **Actor Evolution Engine** | Approved rehearsal frames become new identity references; Prompt DNA; pronunciation dictionaries; identity-drift detection via Vision feature-prints. No fake fine-tuning. |
| **Voice Laboratory** | Recording, import, SNR/level/clipping analysis, non-destructive clean & trim, on-device-only transcription, 10 sample categories, coverage-based voice ranks. **Free offline voice cloning** (Pocket TTS) from authorised samples, consent-gated, every output labelled *synthetic*; **Apple Personal Voice** for your own voice; table reads in cloned voices. |
| **Image generation** | Apple's Core ML Stable Diffusion pipeline (Neural Engine) with the bundled model (or one you import): headshots, candidates from drawings/photos (img2img), storyboards, location references, poster key art. **Speed:** on 8 GB iPhones the model stays loaded between images instead of reloading every time. It's warmed up in the background at launch. It uses DPM-Solver++ with 15 steps (Balanced) or 10 (Eco), and each result shows its time. |
| **Film studio** | Studio → Production → Season → Episode → Scene → Shot → Take, 12 shot types, lens, lighting, wardrobe, seeds, quality reports, approval. Swimming scenes get special coverage and are flagged as demanding. |
| **Film tab** | Three modes. **Text → Video:** a prompt such as "Night pool, slow push in. @Beau faces @CoachHarris" plus lines written "@Beau: You can't beat me." **Image → Video:** your photo, or one the image model creates, becomes the set; the person in it is lifted off for 2.5D parallax, and @mentioned characters join them. **Screenplay → Movie:** plans every shot from the screenplay, films the shots with the cast, edits and exports the movie. With a production selected, @mentions are its characters (played by their actors); without one, they're actors. An option films every new screenplay automatically. Clips are kept in a library with play, share and delete. |
| **Virtual Production (filming generator)** | *Film this shot*, *Film scene* or *Film all*. Each character in the shot is played by their actor's approved reference image, cut out with on-device person segmentation (Vision) and staged according to shot grammar (close-ups frame the subject; over-the-shoulder shots add a soft foreground shoulder; wide shots spread the cast across the frame). The set is a generated location plate, shared by every shot of a scene for continuity, or a 3D CGI set. The camera moves (push, pull, pan, dolly, crane, handheld, orbit) with parallax. Performers breathe and sway, and the speaking character's mouth opens with the loudness of their cloned or system-voice line. Lighting is matched to the set, with depth of field, grade, grain and letterbox. Dialogue, ambience and SFX are mixed into an H.264 clip. Renders are never counted as live action. |
| **CGI** | 8 procedural SceneKit sets rendered on the GPU: Olympic pool, Christmas living room, night street, floodlit stadium, space station, fantasy portal, forest, underwater. PBR materials, shadows, bloom, fog and particle systems (fire, magic, dust, bubbles); no downloaded assets. |
| **VFX** | 17 procedural effects (rain, snow, sparks, embers, magic, bubbles, underwater caustics, fog, dust, lightning, explosion flash, lens flare, light leak, film burn, camera shake, hologram glitch, night vision). On real footage there are also green-screen keying, background replacement via person segmentation, slow motion and speed-up. Every VFX pass renders a new take; the original is never touched. |
| **SFX** | 18 synthesised sound effects (whoosh, impact, punch, splash, explosion, thunder, magic shimmer, riser, heartbeat, laser, sword clash, glass break, engine, portal hum, crowd cheer, whistle, race beep, body fall), suggested automatically from the action line. |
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
