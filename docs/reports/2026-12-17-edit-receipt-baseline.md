# 2026-12-17 Edit receipt, step 0: today's checks after one edit (baseline)

> Measured on 2026-12-17, before PR 1 of the [edit receipt plan](../plans/2026-12-17-edit-receipt.md) (section 11), with the
> user's approval of this run. One ordinary edit, deleting one narration sentence, on a copy of a WhyWithSky episode; then
> today's checks, each call timed on a monotonic clock by a scripted MCP client against a hidden scratch build. The rerun
> after PR 1 uses the same copy and the same edit.
> Result in one line: the seam review today takes well under a second and checks none of the edited track; the delivery
> check (`inspect_video`) did not finish within the 10-minute limit on the debug build, so its baseline still needs a
> release build (section 8).
> After PR 1 (section 12): one `get_timeline changes=true` read covers every audible track and finds the edit's lost words,
> its one spot and "no new cut" in 0.08 s warm and 4.4–5.1 s cold; it misses the stale subtitle line.

## 1. Environment

| | |
| --- | --- |
| Mac | MacBook Pro (MacBookPro17,1), Apple M1 (4 performance + 4 efficiency cores), 16 GB |
| macOS | 26.7.3 (25G342); Swift 6.4.4 (Xcode toolchain) |
| Commit built | `ed320497` (origin/main, "Merge pull request #615"), in a detached worktree |
| Build | **Debug**, as `scripts/check-e2e.sh` builds it (`swift build --build-system native --arch arm64`): SrtFlow and skycut-mcp. 123 s cold for the three products (`-j 6`, `nice 5`, no index store). The web-motion helper in the bundle was a **release** build (41 s), used only to render motion movies during setup (section 2); no measured step calls it |
| Scratch app | Staged like `check-e2e.sh`: bundle id `com.srtflow.e2e<pid>.skystudiosmoke`, ad-hoc signature, fixture home, the Pro fixture on the loopback licence server, `-optimizedMedia.previewMode original`, player muted |
| Launch | Hidden: `open -g -j -n` with the e2e environment passed by `--env`; `set_view mode=background` before opening the project. A guard sampled every 0.25 s for any on-screen window of the app or the app in front (it would have killed it): 7,146 samples over five launches, never visible |
| Load | Shared Mac: other sessions ran Playwright/Chromium and about 90 node processes. The 1-minute load average is in every row below; it was 13–40 in the main run, 2.8–3.5 in the two supplementary runs. During setup it peaked at 248, with memory pressure at "warn" and 14 GB of swap in use |

Debug and release differ most where SkyCut's own Swift code does the signal work (levels, true peak, the mix). Compare
the rerun with these numbers on the same build type; for user-facing times, measure the release build (section 8).

## 2. Test material and setup

**The film.** A copy of "What If Earth Stopped Spinning for One Second" (5:01, 301 s, 24 fps, 1920×1080), 196 clips on
14 tracks, 129 subtitle lines, 93 intentional review marks:

| Track | What |
| --- | --- |
| V1 | 9 generated shots with gaps between them; their own sound is muted on V1 and mostly sits on A9 and A10 |
| V2 | 33 web motions filling the rest |
| A1 | Narration: 76 clips, 230.1 s, from 26 recordings, mostly one sentence per clip with pauses between; plus one picture's own sound |
| A2 | The voice-changed on-camera line (28.25–33.25 s) |
| A3, A4, A11 | Music: library tracks and a generated score |
| A5–A8, A12 | Effects, ambience and clock ticks |
| A9, A10 | The pictures' own sound |

**The copy.** The project and only the 40 media files its records name, laid out as in the WhyWithSky folder, so every
`relativePath` still holds (the media live one level above the episode folder, in `SkyCut/生成`, `SkyCut/配音` and
`SkyCut/音效`, and two other episodes' folders). The episode's `SkyCut/` folder (motion pages, parameters, receipts and
clean-up marks) came along whole.
- **Paths point at the copies, bookmarks removed.** SkyCut's first relink layer is "the original path exists", and
  bookmarks resolve to the originals by inode. Left as they were, the scratch app would have opened the user's originals
  in Downloads, so relative paths alone were not enough.
- **24 audio-library files were not copied** from the user's SkyCut data folder (test tooling never opens or copies it).
  Their paths were made to miss; the scratch app's remoteKey recovery downloaded them from the library's CDN into its own
  cache, in 32.5–41.6 s per launch.
- **The motion movies had been cleaned up** on 2026-12-13: all 33 used were gone, with clean-up marks. `set_motion
  restore=true` rendered them again: a debug helper spent minutes on the first movie (its per-pixel 10-bit conversion), so
  the release helper was used. With it, 32 of 33 took 310.7 s at a load of 60–250, and SkyCut's memory guard stopped
  one render ("the Mac is out of memory"). A retry in a fresh launch took 9.5 s. The movies (2.5 GB) stay beside the copy.

None of this is in the baseline below; it is what made the copy openable and checkable.

## 3. The edit

`delete_items ids=[b5742811]`, one call, one undo step (SkyCut saved version v1 before the round):

| | Clip | Timeline | Source | Words |
| --- | --- | --- | --- | --- |
| Before it | 40dfe19c | 144.075–146.490 | 1.788–4.203 | "Its foundations are locked into the ground." |
| **Deleted** | **b5742811** | **146.761–148.735** | **4.203–6.177** | **"The upper floors are still moving."** |
| After it | 2c3241be | 149.120–152.423 | 6.177–9.480 | "Imagine the stress on the steel columns holding them up." |

- All three are pieces of `SkyCut/配音/A building has a differe.m4a` on A1. The deleted one is the full-sentence clip
  closest to the film's middle (150.5 s), checked against the transcript.
- **No gap was closed.** `delete_items ripple=true` closes gaps only on V1, so A1 now has a 2.63 s gap (146.490–149.120).
  Every other track is untouched and the film stays 301 s.
- **The subtitle line for that sentence stays** (146.749–148.704) and now shows over no speech: `delete_items` doesn't
  touch subtitles under a deleted audio clip, because linkage follows V1.
- **The edit makes no new cut on A1.** Each sentence is already its own clip with a pause on both sides, so the
  neighbours' edges at 146.490 and 149.120 existed before and did not move. What changed is the words heard and one
  subtitle line, not a seam (section 9, item 1).

## 4. Timed calls

Wall time per call, from the client's send to the answer. Jobs were polled with `get_job wait_seconds=1`; "running" is
when the first poll saw it running, so the queue wait was under that. No two jobs overlapped. The main run covers a–e;
row f comes from a second launch that made the same edit on the same prepared copy, because the main run stopped inside e.

| Step | Call | Wall time | Load | Notes |
| --- | --- | ---: | ---: | --- |
| a | `get_timeline` (before the edit) | 0.040 s | 40.5 | 81.6 KB of JSON (about 20k tokens) |
| b | `transcribe` 77 clips, words, first call | 0.123 s | 40.5 | Answers with a job |
| b | its job (`get_job`) | 15.8 s | 30.6 | Running at the first poll (1.05 s); 230 s of narration plus the 5 s line, 717 words, 89 sentences, en_US |
| b | `transcribe` again (cache), 3 pages | 0.135 + 0.089 + 0.041 s | 30.6 | 12,000 characters a page |
| b′ | the same job in the ranged run | 13.1 s | 3.5 | Running at 1.02 s |
| c | `delete_items` | 0.090 s | 25.4 | 0.082 s and 0.084 s in the other two launches (load 2.8, 3.5) |
| d | `listen cuts=true`, run 1 | 0.129 s | 25.4 | 16 positions, 18 edges, all on V1 |
| d | `listen cuts=true`, runs 2 and 3 | 0.025 s, 0.027 s | 25.4 | Same answer |
| d-spot | `look` at 146.49 / 147.75 / 149.12 with `sound=["mix","A1"]` | 7.76 s | 24.3 | The AI's own check of the edited spot (not in the brief) |
| d-spot | `listen from=145.99 to=149.62` | 1.53 s | 23.3 | Levels of the four clips there |
| e | `inspect_video` (whole film), cold | 0.009 s | 13.1 | Answers with a job |
| e | its job (`get_job`) | **> 600.7 s, unfinished** | 13.1 → 3.4 | Stopped at the brief's 10-minute limit; no findings. The warm run was not started |
| e′ | `inspect_video from=140 to=156` (ranged run) | > 3.5 min, unfinished | 3.5 | Stopped: it measures the whole film's mix anyway (section 8) |
| f | `get_timeline` × 3 after the edit | 0.024, 0.021, 0.020 s | 2.8 | 81.2 KB each |
| f′ | `get_timeline` before the edit, under load | 0.036–0.040 s | 40–61 | The main run; up to 0.87 s in an aborted setup launch at load 180 |
| g | Film duration after the edit | 301 s | | Unchanged: no gap closed |

## 5. What today's checks cover

**`listen cuts=true` (the seam review today).** It checks V1 only, by design.
- **What it covered after this edit:** 16 cut positions, the heads and tails of the 9 V1 clips (18 edges). 16 edges
  are "unheard" (the V1 pictures are muted; their sound sits on A9 and A10) and 2 "in_pause" (the on-camera shot at 28.25
  and 33.25 s). It found nothing on speech and nothing on other sound; nothing was speech-unchecked.
- **The edited track was not checked at all.** A1, where the edit is, never appears, and neither do the other 11 audio
  tracks. The deleted span and its neighbours' edges are in none of the three answers, which were identical. On a film
  whose pictures are muted on V1, this review covers almost nothing you can hear.

**The AI's own spot check** (one `look` and one `listen`, 9.3 s together) found what was there, but only because the
driver already knew where to look:
- The middle frame (147.75 s) still shows the subtitle "The upper floors are still moving" over silence on A1.
- Under the gap, the music sits at −30.3 dB and an effect (sfx_0002, from 148.135 s) at −24.8 dB, so the mix never
  falls silent.

Nothing today points the AI at that spot after an edit. It has to remember what it did.

**`inspect_video` (the delivery check).** Its documented scope: the whole timeline; pictures sampled every 0.5 s; the mix
measured per layer; and sound rows such as holes, cut jumps, voice masking and music. It also flags sentence cuts against
cached transcripts, and source cuts inside clips. On this build it produced no result to compare (section 8). By its own
rules, two expectations, neither observed:
- It judges the film as it is, not against the film before, so it has no "words lost" finding.
- Here no sentence was cut and the mix doesn't drop 12 dB, so `sentence_cut` and `audio_hole` would likely not fire.

**Missed by every check today:**
- **Words.** No check compares the words heard before and after an edit. `transcribe` gives them (717 words here), and
  diffing is left to the AI.
- **A subtitle over removed speech.** No check flags it; only a `look` at that moment shows it.
- **Lip sync.** No check compares a picture with its own sound. The only lip-sync spot in this film is the voice-changed
  line (28.25–33.25 s), and this edit didn't touch it.
- **Cuts on audio tracks.** Only V1 seams are judged, by `listen cuts=true`. `inspect_video` looks at audio tracks for
  holes, jumps and masking, not at whether an edge clips a word.

## 6. The person's watch time

- **Today:** the whole film, **301 s (5:01)**, because nothing says what changed or where.
- **With the receipt:** the edited span 146.761–148.735 s plus 1 s either side, so 145.761–149.735 s, **about 4 s**, one
  spot.

## 7. The numbers the receipt must beat

From section 11 of the plan: seam review and delivery checks are timed apart, and the person's time is counted.

| What | Today (debug build) | After PR 1 |
| --- | --- | --- |
| Seam review | `listen cuts=true`: 0.025–0.129 s, covering none of the edited track. Plus the AI's look and listen at the spot: 9.3 s of SkyCut time, plus the AI's own turns (not measured) | `get_timeline changes=true`, covering every audible track; target for a warm receipt under 1 s (to be measured) |
| Freezing inputs | `get_timeline`: 0.020–0.024 s at load 2.8 (0.036–0.040 s at load 40–61) | The receipt's freeze on the project's line should stay in this range |
| Word data | `transcribe` cold: 13.1 s (load 3.5) and 15.8 s (load 31) for 235 s of speech; cached: 0.13 s a page | The receipt's transcription job when the word index lacks coverage (plan 5.1) |
| Delivery check | `inspect_video` whole film: more than 600 s on debug, unfinished; release not measured | Unchanged: the receipt doesn't replace it |
| The person | 301 s | About 4 s (one spot) |
| Words lost / stale subtitle / cuts on A1 | Not reported by any check | Reported: the lost words "The upper floors are still moving", the stale line at 146.749 s, and zero new cuts |

## 8. Why `inspect_video` didn't finish, and what is still needed

- **On the debug build, the whole-film run was still running after 600.7 s.** The load fell from 13 to 3.4 meanwhile, so
  the build, not the shared Mac, held it up. Sampled twice, it was busy in the mix measurement
  (`MixMeasurement.measure` → `AudioStemRender.render` → `TruePeak`, `ExportLoudnessMeter`, the band meters), not idle.
- **A range doesn't make it shorter.** With `from=140 to=156` it was still in the same work after 3.5 min.
  `AIInspectionMeasurement.measure` measures every frame of the timeline (`frames: 0..<count`) whatever range is asked.
  That is the "time per round" cost of a delivery check on a long film, independent of the receipt. It is worth noting
  for the plan's time rule (section 10).
- **Still needed:** the delivery-check baseline on a **release** build (the user's app is one). A cold release build of
  the App costs about 10 minutes of full CPU on this M1, so it needs the user's go-ahead. Then run `inspect_video` twice
  (cold, warm), or else on a CI runner. The rerun after PR 1 should report debug and release side by side.

## 9. Notes for the plan

1. **Acceptance for the WhyWithSky copy.** Section 13 expects "the true verdicts for the two cuts". Deleting a sentence
   in this film makes no new cut (section 3), so the receipt should report the lost words, the edited span, the stale
   subtitle line and no cuts. A cut-verdict test needs another edit: trim a sentence out of the inside of a clip, or close
   the gap by moving the later clips.
2. **Subtitles under deleted narration stay.** The receipt's "Subtitles" item (cues whose text no longer matches the
   words heard) would catch this edit's one line.
3. **Muted V1 pictures.** `listen cuts=true` spends 16 of its 18 edges here on muted pictures. The receipt's "every
   audible track" rule is what covers this film.
4. **Published episodes may have cleaned-up motions.** Any rerun on another episode should expect a `set_motion
   restore=true` first; it is setup, not measurement.

## 10. Deviations from the brief

- **`set_view mode=background` came before `open_project`.** Opened in the default view, the project takes the main
  window and comes forward once (`AIProjectOpenTools.openProject`), and nothing could come to the front.
- **Launch through Launch Services,** not the e2e launcher's direct exec. Executed directly, the app shows its main
  window behind the front windows, which on two displays can be in plain view; `open -j` keeps it hidden. The app's
  preferences therefore went through cfprefsd to the login home: the scratch identity's own plist, deleted after each
  launch.
- **Repetitions.** `listen cuts=true` ran three times as asked. `inspect_video` ran once, unfinished, and not warm.
  `get_timeline` after the edit was timed in a second launch with the same edit. The plan's "three cold and three warm
  runs" were not done.
- **Extra calls**, labelled above: the spot `look` and `listen`, and the ranged `inspect_video`.
- **Setup:** the audio-library files came from the library CDN, the motion movies were rendered again, and two setup
  launches were stopped (section 2).

## 11. The copy for the rerun

The copy stays in the coordinator session's scratchpad, in the `step0` folder:
- the episode copy, put back to the pre-edit state with the 33 motion movies and the 24 library files beside it, and
  every path resolving inside the copy;
- the templates: as copied, and as prepared, which is the state the measurements started from;
- the driver scripts: staging, the hidden launch with its guard, the measured sequence, and the summary.

The deleted clip's short id is `b5742811`; ids come from the clips' UUIDs, so they hold across launches.

## 12. After PR 1 (feat/edit-receipt, b83231c6)

> Measured on 2026-12-17 between 23:29 and 23:37 (UTC+8), on the same Mac and the same copy as sections 4–7, with the same
> build type (debug), at `b83231c6` (feat/edit-receipt, 13 commits on `ed320497`).
> Result in one line: the receipt found the step-0 edit's lost words, its spot and "no new cut", a word clipped by a cut,
> and a sound moved off its picture. It missed the stale subtitle line, and it calls a picture moved along with its sounds
> "No changes". A split of a narration clip is not a no-op in SkyCut today, and the receipt said so (12.5).

### 12.1 Setup

- **Build.** The worktree's debug `SrtFlow` was current: a rebuild did nothing. `skycut-mcp` predated the catalog change
  (`changes`, `since`), so it was relinked (4 s). The web-motion helper was the debug one; nothing called it.
- **Staging and launch** as in sections 1 and 10:
  - its own bundle id (`com.srtflow.e2e<pid>.skystudiosmoke`) and an ad-hoc signature;
  - the fixture home, and the Pro fixture on the loopback licence server;
  - `open -g -j -n`, and `set_view mode=background` before `open_project`;
  - a scripted MCP client, so no AI quota.

  Unlike the E2E suite, `SRTFLOW_RECEIPT_TRANSCRIBE` was left on, so the receipt's own transcription job ran (macOS 26).
- **Four launches**, each from the pre-edit project file:
  - L1: cases 1–6, three warm runs of the step-0 edit, and the `undo round=true` check;
  - L2: a cold sample, then case 4 on the sound, more no-op splits with the subtitles read around one, and a trim inside a
    word;
  - L3: a cold sample;
  - L4: a cold app with the word index L3 left next to the project (the case after a restart).

  L1–L3 started without the copy's word index (`SkyCut/Words`), so their first receipt transcribed.
- **Load** was 1.7–2.6 throughout (step 0's main run: 13–40). The media were in the OS file cache in every launch: they had
  been read before, and there was no `purge`. The window guard took 324 samples over the four launches: never visible, never
  in front.
- **Edits between cases were undone** (`undo steps`, once `undo round=true`). A read after each undo moved the rolling
  baseline back, so each case's receipt shows that case alone.

### 12.2 Results by case

| Case | The plan expects | What the receipt said | Verdict |
| --- | --- | --- | --- |
| 1. First read, before any edit | A baseline for later reads | `no_baseline` in 0.002 s: nothing hashed, transcribed or queued; next_step "edits from now on are compared with this state". The baseline was then captured at the delete | Pass |
| 2. The step-0 edit (`delete_items b5742811`), then three reads | Its words lost; the stale subtitle; the A1 gap; no new cut; the rest unchanged | "1 change(s): 6 word(s) lost in 1 passage(s). 1 spot(s) to watch. Unchanged: 194 run(s)." Lost: "The upper floors are still moving." (146.781–148.641 s; 4.223–6.083 s of the take). The A1 run removed at 146.761–148.735 s is the change and the spot; the 2.63 s gap itself is not named. No cut, which is right: both neighbours' edges met silence before and after. The 13 other tracks unchanged; `could_not_check` empty. Reads 2 and 3: "No changes." The subtitle line: not reported (12.5) | Pass, except the subtitle |
| 3. A cut inside a word | Clipped or maybe clipped, with a verdict | Split `d867aade` at 166.86 s inside "hurricane" and deleted the tail: "7 word(s) lost; 1 word(s) clipped; 1 cut(s) on speech". Verdict `on_speech` ("no pause near it"), suggested 166.542 s, just before the word. Linkage's changes to the two subtitle lines over the deleted tail are listed as items. A trim (`edit_clip source_out`) inside "supersonic" in `febb78af`: clipped, `on_speech` | Pass |
| 4. A picture moved 0.2 s without its sound | Drift | The only picture with linked sound is the voice-changed shot `82c68507` (V1, 28.25–33.25 s): its own sound is muted on A1, and the new voice on A2 shares its link group. `edit_clip start=28.45 alone=true` on the picture moved its sounds too: Linkage moved the A1 and A2 sounds and an effect on A5 with it ("moved 6"). Nothing drifted, and the receipt said "No changes." (12.5). Moving the A2 voice alone by 0.2 s instead: "1 picture(s) out of step with their sound", drift, "the sound now plays 200 ms later against its picture" | Pass for drift; the move: 12.5 |
| 5. No-op edits, then save and reopen | Zero changes | Splits of a V1 picture (160 s), an A5 tick without fades and a V2 web motion: "No changes." each. After save, close and reopen, the rolling read is `no_baseline` (by design). `since=v1` and `since=v3` gave the same receipt as before the save, so the save and reopen added nothing. A split of an A1 narration clip (`30ef62ba` at 3.81 s): 4 changes, all real, because the split changes that clip (12.5) | Pass for the receipt; the narration split is no no-op |
| 6. `since=<version>` from `get_status` | The same as the rolling read | `since=v1` returned the same `changes` object as the rolling read in all four launches | Pass |
| The undo fix | `undo round=true` after the round ended takes the round back | 36 s after the last call: `{"undone": "round"}`, and `b5742811` was back | Pass |

### 12.3 Times

Debug build; wall time at the client, on a monotonic clock.

| Read | Runs | Time | Of it, waiting for inputs |
| --- | --- | --- | --- |
| Step-0 edit, cold: a fresh app and no word index | 3 (L1, L2, L3) | 5.07, 4.46, 4.42 s | 5.02, 4.40, 4.36 s: transcribing the removed span (3.70–6.18 s of the take) and hashing 64 files |
| Step-0 edit, a cold app with the word index carried | 1 (L4) | 0.136 s | 0.074 s: hashing 64 files |
| Step-0 edit, warm (same launch) | 3 (L1) | 0.076, 0.077, 0.076 s | 0.021–0.022 s |
| A read with nothing new | 12 | 0.070–0.078 s | |
| `since=<version>` | 6 | 0.090–0.097 s | Freeze 17–19 ms (reading the version file) |
| The first receipt over another take (cases 3 and 5) | 4 | 4.47–4.62 s | Transcribing that clip and reading its levels |

- **No read became a job.** The longest took 5.1 s of its 25 s.
- **Freezing on the project's line** took 0 ms for rolling reads; step 0's whole `get_timeline` took 0.020–0.024 s.
- **The edits did not get slower:**
  - `delete_items`: 0.035–0.067 s (step 0: 0.082–0.090 s);
  - `split_clip`: 0.035–0.039 s;
  - `undo`: 0.002–0.004 s (`undo round=true`: 0.053 s).
- **Against step 0** (section 7): the seam review was `listen cuts=true` (0.025–0.129 s, none of A1), plus 9.3 s of `look` and
  `listen` at a spot the driver had to know. Now one read covers every audible track:
  - 0.08 s warm;
  - 0.14 s after a restart, with the word index;
  - 4.4–5.1 s fully cold.

  The plan's target for a warm receipt, under 1 s, is met on debug.
- **The cold time is the receipt's transcription**: about 4.3 s for 2.5 s of speech, mostly fixed cost (starting the
  recognizer, detecting the language). Hashing the 64 files took about 0.07 s from a warm file cache. A cold disk was not
  measured.

### 12.4 The person's watch time (the spots' total)

| Edit | Spots | Watch |
| --- | --- | --- |
| The step-0 delete | 145.761–149.735 | 3.97 s (today: 301 s) |
| The cut inside "hurricane" | 164.42–167.86 | 3.44 s |
| The trim inside "supersonic" | 159.852–164.4 | 4.55 s |
| The narration split | 0.205–7.453 | 7.25 s |
| The voice moved 0.2 s (drift) | 0–34.25 | 34.25 s, inflated (12.5) |
| The picture moved 0.2 s with its sounds | 0–44.75 | 44.75 s, inflated (12.5) |
| The no-op splits | None | 0 s |

### 12.5 False alarms, misses and odd things

**False alarms:** none where nothing changed: the picture, effect and motion splits, the save and reopen, the repeat reads and
`since`. One description misleads. The narration split's 16-ms fade at the join (item 4 below) comes back as "1 cut(s) on
speech", with the same word clipped twice, once per side, though no sound was removed.

**Misses:**

1. **The stale subtitle line** "The upper floors are still moving" (146.749–148.704 s), now over no speech, is not reported,
   and nothing says why.
   - Cause: `EditReceiptParts.heard(in:runs:words:)` gives up on a cue when any heard run in its window has no word data.
     Here the music bed (A3) and an effect (A5) play under it.
   - So a film with music under its narration never gets this check, and `could_not_check` doesn't name the skipped cue.
   - Fix: count only sound that can carry words (voice role, or covered by the index), and treat music and effects as
     wordless; otherwise name the skipped cue under `could_not_check`.
2. **A picture moved along with its sounds reads as "No changes."**, with next_step "Nothing changed. Report to the user that
   the rest is unchanged."
   - What changed: the shot, its voice and an effect now start 0.2 s later against the music and the V2 graphics.
   - Cause: the gap before them grew. `EditReceipt.isEmpty` and the summary ignore edited spans where only a gap changed.
   - Fix: count those spans in the summary and in `isEmpty` (for example "3 run(s) moved +0.2 s after a gap grew"), and
     let next_step say so.

**Odd:**

1. **Spots for a gap-only change cover the whole gap**: on A2 from the film's start, on V1 from the previous clip's end to
   the next clip's start. A 0.2-s move gives a 34–45-s spot; the moved edge ± 1 s would do.
2. **Word texts keep the recognizer's leading space**: `" hurricane"` in `words.clipped`, and the spot reason reads
   "clipped word “ hurricane”". Lost passages are trimmed.
3. **A word whose midpoint is the cut counts as both lost and clipped** ("hurricane" in case 3).
4. **A split of a narration clip changes it.** The receipt found this; it is not this PR's code. Checked with `get_subtitles`
   before and after the split:
   - `TimelineClipSplit.make` keeps the clip's 16-ms de-click fade-out on the left piece, now at the cut, and builds the right
     piece without fades. The join gets a fade dip, and the clip's end loses its fade. All 76 narration clips here have
     11-ms and 16-ms fades.
   - Linkage deletes the subtitle line over the right half ("is going to stop the Earth from spinning", 4.349–6.374 s) and
     shortens the one across the cut (2.505–4.299 s → 2.505–3.81 s). `CaptionSourceFollow` documents the gap: right-half
     cues still name the left piece.

   The second loses the user's data: a subtitle line is gone after a plain split. It belongs in the backlog, or a bug fix of
   its own.

### 12.6 Deviations from the brief

- **Case 4 as written** (move the picture, not its sound) can't make drift on this episode. Linkage moves what sits under a V1
  picture, and `alone=true` doesn't stop it. Drift was made by moving the sound instead.
- **The receipt's own transcription was on**, unlike in the E2E suite.
- **`skycut-mcp` was relinked**; `SrtFlow` was already current.
- **The cold runs had a warm file cache**: no `purge`, which needs administrator rights.
- **Not part of this rerun:** `inspect_video` and the release build.
- **The copy:**
  - its project file was put back after every launch;
  - the word index the receipt wrote (`SkyCut/Words`, one file) was removed at the end and kept with the results.

  The driver and the per-call results are in the coordinator session's scratchpad: `step0/pr1`, and `step0/results-pr1-L1`
  to `step0/results-pr1-L4`.
