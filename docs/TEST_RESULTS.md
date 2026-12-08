# Test results — V0.1.0 (run 2026-12-06)

These are real outputs from this repository's code, not simulated ones. The raw logs are in `docs/test-logs/`.

## Environment
- Linux container, Docker image `swift:6.0-noble` (Swift 6.0.3), ffmpeg 6.1.1.
- The acceptance run used `docker --network none`: loopback interface only, no DNS. That makes it a true offline / airplane-mode test.
- **Not tested:** anything that needs iOS (SwiftUI, AVFoundation, Vision, Core Image, camera, speech). There was no Mac or iPhone available.

## Unit tests — 46 of 46 passed
`swift test` gave: `Executed 46 tests, with 0 failures (0 unexpected) in 2.722 seconds`.

| Suite | Tests |
|---|---|
| StorageTests | 5 |
| ScriptTests | 8 |
| CanonTemplateTests | 4 |
| JobQueueTests | 4 |
| SkillForgeTests | 5 |
| IntelligenceTests | 3 |
| TimelineTests | 6 |
| CompositingTests | 5 |
| PlatformTests | 5 |
| PipelineTests | 1 |

The per-test list is in `docs/test-logs/unit-tests-2026-12-06.log`.

## Offline acceptance run — all 15 steps passed
| # | Scenario | Result (from the log) |
|---|---|---|
| 1 | Create a project, then reopen it in a new process | Same project ID after reopening; the parent TV adaptation is unchanged |
| 2 | Import an EPUB book and a DOCX script | Immutable sources with SHA-256. EPUB: 3 chapters, 349 words. Canon verified 3/12. |
| 3 | Local AI request | Rules engine built a 4-act Christmas adaptation plan. `addCoStar` reported the honest missing piece, `actor.render`, with alternatives. |
| 4 | Scene breakdown | 9 scenes, 6 characters, 6 locations, about 5 min 13 s |
| 5 | JARVIS — BEGIN PRODUCTION | Stopped at step 8/18 with "Record live-action takes…" |
| 6 | Record or import footage | 9 green-screen takes (1280×720, 6 s, with audio) logged; the pipeline then asked for co-star layers |
| 7 | Co-star layers and set plates | 19 layers and 6 plates attached |
| 8 | Segmentation, compositing, VFX, assembly, mix, QC | Resumed to 16/18 and asked for cut approval |
| 9 | Edit multiple clips and add music | Split, trim, cross-dissolve, subtitle, music bed; 10 clips, revision 16 |
| 10 | Approve and export | Pipeline 18/18. **720p HEVC labelled "Native 720p"** and **1080p H.264 labelled "upscaled from 720p — not native"**. ffprobe found hevc, aac and mov_text streams, and the full decode was clean. |
| 11 | Swift compositor on a real frame | Subject coverage 9.5%, composited onto the plate with snowfall |
| 12 | Crash recovery | `kill -9` at 3/6, recovered, completed 6/6 with attempts=2 |
| 13 | Skill Forge | Found the `subtitles.fromScript` gap, designed a 3-step workflow, test PASS (2.69 ms), approved, and generated 42 subtitle cues |
| 14 | Privacy audit | 0 network requests and 0 external hosts allowed; `api.openai.com` was denied |
| 15 | Dashboard | 9/9 scenes covered, 1 timeline, 2 exports; still required: reference images for 5 digital actors |

**About the test footage:** steps 6–7 use synthetic footage made by ffmpeg (a coloured figure on green with tone "dialogue"),
not a real performance. The visual composites were checked by extracting frames (`test-output/export-frame-*.png`).
