# V0.1.0 acceptance tests — status

**Automated** = verified by XCTest in the iOS Simulator on every GitHub Actions run (`ZMFStudiosTests`).
**Device** = needs the physical iPhone 16 Pro (camera, microphone, Apple Intelligence, airplane mode) — follow DEVICE_TESTING.md.
Nothing below is marked passed unless the CI run verifies it.

| # | Test | How it is verified | Status |
|---|---|---|---|
| 01 | Create and save a digital actor | `PersistenceTests.testActorPersistsAcrossContainerRestart` | Automated ✅ |
| 02 | Import authorised photographs | Actor editor (PhotosPicker) + consent gate; consent logic in `testConsentRevocationBlocksUse` | Device (logic automated ✅) |
| 03 | Record and save a voice sample | Voice Lab recorder; analysis covered by `testProceduralAudioAndVoiceAnalysis` | Device (analysis automated ✅) |
| 04 | Restart and retain actor records | Container closed and reopened from disk in `testActorPersistsAcrossContainerRestart` | Automated ✅ |
| 05 | Import PDF / EPUB | `testPDFImport`, `testEPUBImport`, DRM refusal `testDRMEPUBIsRefused` | Automated ✅ |
| 06 | Analyse complete contents | Every page/spine item read; hierarchical summaries; `testFallbackChunking`, `testEntitiesFound` | Automated ✅ |
| 07 | Screenplay with an installed local LLM | `testLocalLanguageModelIfAvailable` — **skipped on CI** (simulator has no Apple Intelligence) | Device |
| 08 | 25–45 min episode plan | `testEpisodePlanAndRuleBasedScreenplay` (45 min → ≥25 scenes) | Automated ✅ |
| 09 | 60 min feature screenplay & runtime plan | `testFeaturePlan` (≥35 scenes, 3 acts); runtime review flags short drafts | Automated ✅ (full-length *prose* needs the device LLM) |
| 10 | Assign actors to roles | Casting Director UI; recommendation/consent filtering tested | Automated ✅ / Device |
| 11 | Scene and shot list | `testSwimmingShotPlan`, shot planning in pipeline test | Automated ✅ |
| 12 | Real local model inference | Model Manager › Benchmark (Apple FM / Core ML SD) | Device |
| 13 | Import and edit live-action footage | Shot takes, trims, timeline export (`testTitleCardRenderAndExport` exercises the compositor) | Device (compositor automated ✅) |
| 14 | XP after an approved activity | `testRelevantSkillsImprove`, `testQualityStaysSeparateFromXP` | Automated ✅ |
| 15 | Quality separate from XP | `testQualityStaysSeparateFromXP` | Automated ✅ |
| 16 | Real playable final-cut export | `testTitleCardRenderAndExport` produces an MP4 with a video track and correct duration | Automated ✅ |
| 17 | Play the export in ZMF+ | AVPlayer in ZMF+ | Device |
| 18 | Airplane mode | App contains no networking code | Device |
| 19 | No external transmission | `scripts/privacy_check.sh` fails the build on any networking API / URL | Automated ✅ (static) |
| 20 | Recover interrupted job | `testResumeSkipsCompletedStagesAndScenes`; launch marks running jobs *Interrupted* | Automated ✅ |
| 21 | Benchmark installed models | Model Manager benchmarks record time, steps, device | Device |
| 22 | Unsupported capabilities reported accurately | `testCapabilityReportIsHonest` | Automated ✅ |
| 23 | Revoked permissions prevent use | `testConsentRevocationBlocksUse` | Automated ✅ |
| 24 | Builds without compilation errors | GitHub Actions `Build unsigned IPA` job | Automated ✅ |
