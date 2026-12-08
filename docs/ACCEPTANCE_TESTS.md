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

## Omniverse, voice and demo-cast tests (`ZMFStudiosTests/OmniverseTests.swift`)
| Test | Covers |
|---|---|
| testFoundingUniversesAndPhaseZero | U-001…U-006 + hidden Earth Prime; only U-001/U-002 visible in Phase 0; MCU / OUAT rights-locked |
| testDemoProductionRegistersInSynchronisedMotionWithCharacterNames | Demo is P-code in U-002, Phase 0 slate; characters coded; character-name billing |
| testTenConsistentDemoActors | 10 fictional demo actors, unique fixed seeds, idempotent install, stable prompt DNA |
| testDemoVoicesAreBundledAndLoadable | All ten reference voices ship in the app and load |
| testOneActorTwoCharactersAreNotRelated | Actors separate from characters; no implied kinship |
| testNewUniverseAndThirdPartyLock | Class B new universe + internal connection plan; third-party → locked export |
| testTrailerReferencesParentAndCreatesNoCanon | Trailers reference their parent production |
| testGenrePreservationBlocksPowersInGroundedUniverse | Universe rules / genre preservation |
| testDeathConflictThenAlternateTimeline | Death contradiction blocks approval; alternate timeline resolves it without touching canon; revision recorded |
| testPhaseGeneratorAppendsAndRevealsWithoutThirdParty | Phase I planned, reveals U-003/U-004, no premature Earth Prime reveal, greenlight places on slate |
| testWorldTreeDNA | Biological + adoptive ancestry traversal, no duplicates |
| testAutonomousSettingsLockConsent | 20 capabilities; consent / third-party restrictions cannot be relaxed |
| testBundledModelsAbsentInSimulatorAreReportedHonestly | Capability report says "Needs model" when weights are absent |

## Virtual production, VFX, SFX and CGI tests (`ZMFStudiosTests/VirtualProductionTests.swift`)
| Test | Covers |
|---|---|
| testFilmsAShotWithTheCastIntoRealVideo | End to end: cast character → performer plate → set → VFX → SFX/ambience mix → MP4 with video + audio tracks, correct duration and size; take kind *Virtual Production Render*; the cut counts it as rendered, not live action |
| testConsentBlocksFilmingARealLikenessWithoutPermission | Real-person likeness without consent cannot be filmed; no take is created |
| testRendersAreNeverLiveAction | Take kinds, cut reports and CutVersion keep renders separate from live action |
| testCoveragePrefersApprovedTakeThenNewestRender | Cut uses the approved take first, then the newest render; previews never count |
| testCapabilityReportStaysHonest | Virtual production / VFX / SFX available; photoreal text-to-video still *unavailable* |
| testEveryVFXKeepsTheFrameAndRenders, testLightningActuallyFlashes, testParticlesAreDeterministicAndVisible, testChromaKeyRemovesGreenOnly | VFX library |
| testMouthOpensWithDialogue, testCutoutKeepsPlateSize, testEnvelopeFollowsSpeech | Performer cutout, no invented mouth without a face, dialogue loudness envelope |
| testStageLayoutFollowsShotGrammar | Close-up, over-the-shoulder and wide staging; camera parallax |
| testCGISetsBuildWithACamera, testCGIRendersAFrameWhenMetalIsAvailable | All 8 SceneKit sets build; GPU frame render (skipped only if the simulator has no Metal) |
| testSoundEffectsAreDeterministicAndNormalised, testSoundEffectRendersAudioFile, testSuggestionsFollowTheScript | SFX synthesis and script-driven suggestions |

## Film tab tests (`ZMFStudiosTests/FilmStudioTests.swift`)
| Test | Covers |
|---|---|
| testMentionsResolveToCharactersAndDialogue | @mentions → CHARACTER cast, `@Name: line` dialogue per speaker, uncast/unknown reported, camera/night/framing parsed, no people in set prompts |
| testMentionWithoutProductionUsesActors, testMentionAutocomplete | Actor mentions for quick clips; autocomplete chips |
| testImageToVideoWithMentionedCharacter | Photo → 540p video with a mentioned character, saved to the clip library |
| testTextToVideoOnACGISet | Prompt → CGI set + cast + suggested VFX (skipped only without Metal) |
| testConsentStillGuardsMentions | Mentioning a real likeness without consent cannot be filmed |
| testFastFrameWriterProducesExactLength | GPU frame writer: exact duration and size |
| testFasterImageDefaults | 15-step Balanced diffusion, 24 fps filming |

## V0.2.0 Autopilot, uploads and AI design tests (`ZMFStudiosTests/AutopilotTests.swift`)

| Test | Proves |
|---|---|
| `testWordDocxImports`, `testRTFAndODTImport`, `testEPUBStoredAsFolderImports` | Word, RTF, OpenDocument and folder-EPUB uploads are read in full, split into chapters |
| `testMisnamedFilesAreSniffed`, `testUnsupportedFormatsExplainWhatToDo`, `testPickerAcceptsEveryReadableType` | Files are identified by content; nothing is greyed out; Pages/.doc get instructions |
| `testHeuristicPlanReaderNeedsNoModel`, `testAIPlanReaderUsesModelJSON`, `testBadModelAnswerFallsBackToRules`, `testLongPlansAreReadInFull` | The development plan becomes a production brief (title, format, episodes, runtime, genres, characters, look) |
| `testShotDesignerParsesModelDesignAndInventsEffects`, `testDirectClipWritesDialogueForMentionedCharacters` | The model's VFX/SFX/set/camera design is applied; invented sounds/particles are kept; image→video only for cast-less frames |
| `testCustomSFXSynthesisesAudio`, `testCustomVFXDrawsParticles` | Designed sounds and particle effects are real audio and real pixels, clamped to safe ranges |
| `testStoryboardPromptsUseCharactersAndTheirActorsLook` | Storyboards are written as `@Character` prompts and drawn with the cast actor's look, never the actor's name |
| `testAutopilotCreatesProductionFromPlanAndRedoResets`, `testRestrictedAdaptationsAreNeverPublished` | Five approval gates; redo resets the stage; unrecorded-rights adaptations stay private |
| `testModelOutputIsCleaned`, `testRouterReportsEngineHonestly` | Reasoning tags are stripped; the rule-based fallback is labelled "not AI" |
