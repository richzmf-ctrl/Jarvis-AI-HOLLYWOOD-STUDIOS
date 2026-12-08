# Device testing on iPhone 16 Pro

Run these after installing the signed IPA. Use airplane mode for steps marked ✈︎.

1. ✈︎ Onboarding: name the studio, choose a logo and genres, install the *Synchronised Motion* demo.
2. ✈︎ Talent › Create Digital Actor (Original). Kill the app, relaunch — actor is still there.
3. ✈︎ Create a Photo-to-Actor with 3+ photos; tick "real person" and consent. Check the passport shows permissions.
4. ✈︎ Voice Lab: record a Neutral sample; check level/noise metrics; tap *Transcribe (on-device)* (works offline for English once Siri/dictation assets are on device).
5. Studio › Model Manager › *Benchmark language model* (needs Apple Intelligence on). Record the time — this is TEST 12/21.
6. Create › import a DRM-free PDF or EPUB, confirm rights, greenlight, then *Generate screenplay*. Leave the app mid-job, force-quit, relaunch: Production Queue shows *Interrupted* → *Resume from checkpoint*.
7. Casting: accept a recommendation or override; run an audition with the camera.
8. Scenes & Shots: film a take for a shot; approve it; check the actor's career timeline gained XP and the measured-quality card is separate.
9. Editor: assemble rough cut → export 1080p → status shows how many shots are live action vs previews/slates.
10. Release: build trailer, compose poster, *Release to ZMF+*; play it in ZMF+, leave mid-way, *Resume*.
11. Actor passport: revoke consent; verify casting, generation, table read and export are blocked.
12. Settings › Create local backup; find it in Files.
13. Thermal: run several image generations in Cinema profile; when the device reports *Serious*, generation is refused until it cools.
14. ✈︎ Talent › Demo Actors: generate headshots; regenerate one actor — same seed gives the same face.
15. ✈︎ Voice Lab (any demo actor): *Perform line in cloned voice*. Record your own actor's 10 s Neutral sample and clone it. Output is listed as SYNTHETIC.
16. ✈︎ Revoke voice consent on your actor → cloning is refused.
17. ✈︎ Screenplay › *Table read in cloned voices* — lines are attributed to CHARACTER names.
18. ✈︎ Studio › Infinite Omniverse: Phase 0 shows Synchronised Motion; the map shows U-003/U-004 as CLASSIFIED and hides U-005/U-006/Earth Prime until the Canon Vault toggle is on.
19. ✈︎ Create a fantasy production → it is registered as a new universe with an internal connection plan. Mark a character deceased, write a sequel with them, tap *Check canon & approve* → blocker; resolve via *Alternate timeline*.
20. ✈︎ Autonomous Studio: enable, *Run one step now* several times; watch the queue advance and pause with the device warm.
21. ✈︎ Scenes & Shots (demo production) › a dialogue shot › *Film this shot with the cast*. Check the following:
    - the cast list shows CHARACTER names;
    - the render plays with the set, camera move, the speaker's mouth moving with the cloned line, and ambience and SFX;
    - the take is labelled *Virtual Production Render*.
22. ✈︎ *Film scene* on the swimming scene with backdrop *CGI set* → the Olympic pool set renders with caustics and bubbles.
23. ✈︎ Editor › Assemble rough cut → report says *COMPLETE (VIRTUAL PRODUCTION)* or *INCOMPLETE* with live-action vs rendered counts. Clips show *Rendered* pills.
24. ✈︎ Film a live-action take, then use *VFX…* on it: green-screen key or *Replace background*, slow motion 50 %, rain. This produces a new *Transformed Footage* take, and the original stays unchanged.
25. ✈︎ Studio › VFX & CGI Studio: render a preview of each set; audition sound effects. Audio Studio › add SFX to the library.
26. ✈︎ Revoke likeness consent on a real-person actor cast in a shot → *Film this shot* is blocked.
27. ✈︎ Talent › Demo Actors › generate all headshots. After the first image (first launch also warms up the model), each headshot should take seconds, not minutes; the status shows the time per image.
28. ✈︎ Film tab › Text → Video, production *Synchronised Motion*: type `Night pool, slow push in. @` and pick Beau and Oliver from the chips. Add `@Beau: You can't beat me.` and `@Oliver: Watch me.` → *Film it*. Both characters appear, each speaker's mouth moves on their own line, and the clip is saved in *Your clips*.
29. ✈︎ Film tab › Image → Video: choose a photo of a person → *Animate the person* → the person moves against the background; add `@Maya` → Maya joins the shot.
30. ✈︎ Film tab › Screenplay → Movie on a production with a screenplay → *Make the movie* → ZMF+ plays the exported cut, labelled virtual production. Turn on *Automatically film every new screenplay*, generate a screenplay, and the movie is made when it finishes.

## V0.2.0 on iPhone 16 Pro

31. **Settings › Model Manager / Capabilities**: "Language Model" shows *Qwen3 4B Instruct (built-in, llama.cpp)* as Available. Run the language benchmark: expect roughly 10–20 words/s.
32. **Create › Autopilot › Upload development plan**: pick a PDF, a Word .docx and an EPUB from iCloud Drive — each loads with a word count. Share a PDF from Mail/Files with "Open in ZMF Studios": it appears at the top of Create.
33. **Start Autopilot**: the brief shows the title, format, characters from your plan. Approve.
34. The screenplay is written scene by scene (the log ends with "AI writer: Qwen3… answered N of N requests"). Read it, approve or Redo with notes.
35. Casting: every character gets an actor (new fictional actors get headshots). Approve.
36. Storyboards appear with `@Character` captions; each shot shows its VFX/SFX design (`*` = invented by J.A.R.V.I.S.). Approve.
37. Filming runs scene by scene, then the final cut exports. Play it; approve to release on ZMF+ (adaptations without rights stay private).
38. **Film tab**: type `@Name runs through the storm` with "J.A.R.V.I.S. directs it" on — dialogue lines are added and the clip has designed effects.
39. Put the phone in Low Power Mode or let it warm up: Autopilot pauses with a reason and **Continue** resumes from the same stage.
