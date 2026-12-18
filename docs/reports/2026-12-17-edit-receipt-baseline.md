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
> After PR 2 (section 13): the stale line and the gap are found too, and the fixes apply in both permission modes. A stale
> revision is refused. Reads got slower: 0.11 s warm, 5.2–5.3 s cold, and 4 s after an undo. The read after a resync fix
> offers to undo that fix.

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

## 13. After PR 2 (feat/edit-receipt-2, ae29cc77)

> Measured on 2026-12-18 between 18:55 and 19:14 (UTC+8), on the same Mac and the same copy as section 12, debug build, at
> `ae29cc77` (feat/edit-receipt-2, 60 commits on main with PR 1, #618). Section 12 measured PR 1 before its four fix rounds,
> so the differences below are PR 1's fix rounds and PR 2 together.
> Result in one line: section 12's two misses are gone. The fixes apply through `edit_clips apply_fixes` in both permission
> modes, a stale revision is refused, and SkyCut's time per round matches the client's. Reads got slower: +0.04 s
> warm, +0.8 s cold, and 4 s instead of 0.08 s after an undo. The read after a resync fix offers to undo that fix.
> Fix round 2d (plan items 102–108): the resync loop, the 4 s on every read after an undo, the effect listed as moved and the
> doubled word are fixed. Against PR 1's own build the same evening (13.3), every read is as fast or faster: warm, nothing
> new and `since` 15 ms faster, the cold read the same within its noise, a read after an undo 0.1 s from the second one on.

### 13.1 Setup

- **Build.** `swift build --build-system native --arch arm64` of SrtFlow, skycut-mcp and skycut-web-motion at `ae29cc77`, at
  `nice 10` and `-j 4`. It took 14 s and compiled nothing: the worktree's last check build was already at that commit. The
  index store was left on as that build had it, since turning it off would have recompiled everything.
- **Staging and launch** as in 12.1:
  - hidden `open -g -j -n`, a scripted MCP client, and the receipt's own transcription on;
  - the driver runs PR 1's cases unchanged (same edits, same order) and adds PR 2's;
  - `get_status` `round` is read after each round. A 32-s idle lets a round end; between cases the round is read while it
    still works.
- **Permission modes.** The scratch app starts in request approval. Full access was turned on through its own
  `set_settings`: SkyCut asked, and the driver, as the user, repeated the call with the `confirm_token`. Turning it on also
  calls Sky Studio for `/models` and the voice-consent record. The loopback fixture answered those with 404 and 405, and
  the calls were logged; nothing reached Sky Studio.
- **Launches**, each from the pre-edit project:
  - P2-L1 `full`, no word index;
  - P2-L2 `extra`, no index;
  - P2-L3 `cold`, no index;
  - P2-L4 `cold` with P2-L3's index (the restart case);
  - P2-L5, a cold launch sampled during its cold read, kept out of the times.
- **Load** was 1.4–2.8 (section 12: 1.7–2.6), with the media in the file cache as before. The window guard took 5,512
  samples: never visible, never in front.
- **Two runner faults**, both fixed in the runner (deviations, 13.7):
  - Each launch's new identity asked macOS on screen for access to the folder that holds the copy.
  - The clean-up missed the scratch apps, so P2-L2 to P2-L4 ran beside the earlier launches' apps, still running hidden
    and idle.

### 13.2 Results by case

PR 1's cases, run again:

| Case | What the receipt said now | Verdict |
| --- | --- | --- |
| 1. First read | `no_baseline` in 0.005 s | Pass |
| 2. The step-0 edit | "2 change(s): 6 word(s) lost in 1 passage(s); 1 subtitle(s) not matching; 1 gap(s) changed (A1 0.656 → 2.630 s). 1 spot(s) to watch. Unchanged: 194 run(s)." The stale line "The upper floors are still moving" (146.749–148.704 s, heard: nothing) and the A1 gap are now reported (section 12.5's misses, fixed in PR 1's fix round 1). No cut; one spot, 145.749–149.735 s (`P2-L1/008-c2-read-1.json`) | Pass |
| 3. A cut inside "hurricane" | 7 words lost, "hurricane" clipped, `on_speech` ("no pause near it", suggested 166.542 s). A click hint at −38.4 dB, the stale line "starts at 252 kilometers an hour", the A1 gap 1.835 → 4.668 s. Fixes: f2, a 10-ms click fade, ready; f1, the cut moved into a pause, held: "no measured pause within reach" (`P2-L1/035-c3-read.json`). The trim inside "supersonic" (P2-L2): clipped, `on_speech`; its cut fix is held with "a fade or transition is at this cut", because the trimmed clip keeps its 16-ms fade-out (`P2-L2/035-c3b-read.json`) | Pass |
| 4. The picture moved 0.2 s | It moves its sounds with it, as in section 12. Now "2 run(s) moved against what is around them (V1 picture +0.200 s, A5 sound +0.000 s)" instead of "No changes." The A5 entry is an effect that didn't move (13.5 item 4). The voice moved alone (P2-L2): "1 picture(s) out of step with their sound", with a resync fix ready | Pass, with one false move |
| 5. No-op splits, save and reopen | "No changes." for the V1, A5 tick, V2 motion and A1 narration splits. The narration split is a no-op now: B138 was fixed after section 12. After save, close and reopen: `no_baseline`; `since=v3` and `since=v1`: "No changes." | Pass |
| 6. `since=v1` | The same `changes` as the rolling read in all four launches, except `fixes.revision`, which each read gets its own of | Pass |
| The undo fix | `undo round=true` after the 36-s idle: `{"undone": "round"}` (`P2-L1/016-u-undo-round-after-idle.json`) | Pass |

PR 2's cases:

| Case | What happened | Verdict |
| --- | --- | --- |
| Fixes, request approval (case 3's edit again) | The read lists f2 ready under revision `p3-r23`. `edit_clips apply_fixes=p3-r23` answers `needs_confirmation` with the list and a `confirm_token`, and the timeline, compared clip by clip, is unchanged. The same call with the token applies f2: `fade_out` 0 → 0.01 on that clip only, version v5 saved first. The next read lists only that change, but the cut is still on speech with "hurricane" clipped: a fade keeps the words. One `undo` puts back the state of the read, and the read after shows the clipped word with the click fix ready again (`P2-L1/064-fa-read.json` to `073-fa-read-after-undo.json`) | Pass. The word stays clipped because no pause is within the 0.3-s reach |
| Fixes, full access | `set_settings` asked, then took the token (`P2-L1/078`, `079`). The same edit's f2 was applied at once (0.149 s, version v7), with the same reads after it as above (`P2-L1/085-fc-read.json` to `092-fc-read-after-undo.json`) | Pass |
| The word whole again (added: "ground.", A1 40dfe19c) | Two splits leave a piece with no fades that ends 4.02 s into its take, inside "ground."; its tail is deleted. f1 is ready: `source_out` 4.02 → 4.213, into the pause. Applied in full access. The next read shows no clipped word, the cut is `in_pause` and clean, and only that clip and the gap after it changed (A1 0.731 → 0.538 s). One `undo` brings back the clipped "ground." with f1 ready again (`P2-L1/110-fv1-read.json` to `117-fv1-read-after-undo.json`) | Pass |
| Resync, request approval (added: the voice moved 0.2 s alone, P2-L2) | f1 (A2 28.45 → 28.25 s) asked, confirmed and applied; one `undo` puts it back. The read right after the fix reports the fix itself as drift ("A2 sound −0.200 s") and offers f1 back to 28.45 s (`P2-L2/049-fr-read-after-fix.json`) | Fail (13.5 item 1) |
| Stale revision | The older list `p3-r27` answers `stale_revision` ("not the latest list of fixes for this project (p3-r29 is)"). The latest list `p3-r29`, applied after a V1 split, answers `stale_revision` ("the project changed since that read"). Nothing was applied either time, timeline compared (`P2-L1/094-fc-stale-older.json`, `098-fc-stale-latest.json`) | Pass |
| Time per round | 13.4 | Pass |

**Out of MCP's reach.** These are left to the checks:
- a hand edit held by every later fix;
- the popover ("Fix these", the rows, "Watch only these spots");
- typing kept through a restore.

The checks are `scripts/check-edit-receipt.sh` (FixChecks, HandsOffChecks, PopoverChecks, RoundTimeChecks),
`scripts/check-project-versions.sh`, `scripts/check-player-clock.sh` and the rendered pictures. None of them was run here.

### 13.3 Times

Debug builds; wall time at the client, on a monotonic clock. The sampled phases are left out.

**PR 1 against PR 2, the same evening** (fix round 2d, item 6; it replaces the comparison with section 12's other day). Measured
2026-12-18 20:25–20:36 on the same Mac and an APFS clone of the copy: debug builds of PR 1 (A: `1d37e642`, origin/main, in a
temporary worktree) and of PR 2 after round 2d (B: `244fab29`); the driver's `timing` mode (the step-0 delete and the cold
read; three warm cycles of undo, read, delete, read; three reads with nothing new; a `since` read; undo and two reads); one
hidden launch at a time, A B B A twice, then twice more because the cold read spread widely. A launch's value is the median of
its reads of that kind; each B launch is matched with the A launch beside it.

| Read | PR 1 (A) | PR 2 after round 2d (B) | Median of matched B − A | Consecutive A runs: median (largest) |
| --- | --- | --- | --- | --- |
| Step-0 edit, cold: a fresh app, no word index (8 each) | 4.63–5.21 s, median 5.02 | 4.70–6.17 s, median 5.06 | +0.022 s (the first two sets: +0.205 s) | 0.167 s (0.421 s) |
| Step-0 edit, warm (24 each) | 0.096–0.107 s, median 0.099 | 0.081–0.163 s, median 0.084 | −0.015 s | 0.001 s (0.003 s) |
| A read with nothing new (24 each) | 0.096–0.101 s, median 0.099 | 0.080–0.103 s, median 0.083 | −0.015 s | 0.001 s (0.002 s) |
| `since=<version>` (8 each) | 0.119–0.120 s | 0.104–0.109 s | −0.015 s | 0.000 s (0.001 s) |
| The first read after the first undo (8 each) | 4.24–4.31 s | 4.18–4.35 s | both fail language detection once | |
| Every later read after an undo (24 each) | 4.03–4.16 s | 0.099–0.123 s | −4.0 s | 0.022 s (0.070 s) |
| The read after that (8 each) | 0.097–0.103 s | 0.083–0.085 s | −0.016 s | 0.002 s (0.005 s) |

- Every read type meets the bar: the median of its matched differences is no larger than the spread of consecutive A runs.
  The cold read's own work is about 80 ms in both. The rest is the wait for the system's speech service, whose spread the
  first two sets show (one B launch at 6.2 s). The "+0.8 s cold" below, against section 12's other day, does not reproduce
  against PR 1's own build.
- Warm reads are 15 ms faster than PR 1's: round 2d made the cut judge's subtitle evidence cheap, and the canonical form PR 2
  had added to every read is gone.
- The person was away for every launch, no window came forward, and nothing was left in the login home. The results are in
  `receipt-step0/results-pr2-T-A1` to `-T-B8`.

Against section 12 (b83231c6, PR 1 before its fix rounds), at `ae29cc77` before round 2d: warm 0.076 → 0.113 s, nothing new
0.074 → 0.117 s, `since` 0.093 → 0.140 s, cold 4.46 → 5.29 s (medians), a cold app with the word index carried 0.136 →
0.224 s, the first receipt over another take 4.5 → 4.7 s, after an undo 0.075–0.221 → 4.07–4.38 s. Where that time went is
below.

**The edits got faster.** A round's first change also saves the round's starting version, so it is slower:
- `delete_items`: 0.035–0.067 s → 0.006–0.012 s, and 0.035–0.040 s as a round's first change;
- `split_clip`: 0.035–0.039 s → 0.006–0.011 s, and 0.06–0.07 s as a round's first change;
- `edit_clip`: 0.037–0.042 s → 0.008–0.014 s, and 0.031 s as a round's first change;
- `undo`: unchanged at 0.002–0.004 s;
- `undo round=true`: 0.053 s → 0.092 s.

`edit_clips apply_fixes` took 0.149–0.172 s: the dry run again, the `before_fixes` version and the commit. Its question in
request approval took 0.002 s.

Where the time went at `ae29cc77` (round 2d took out the subtitle evidence's scan and the canonical form, and remembers a
failed detection):

- **Warm, nothing new and `since` (+35–50 ms).**
  - All of it is analysis after the inputs are in. `analysis_ms` went from 68–74 to 103–126. Freezing added 2–6 ms and
    waiting 4–6 ms.
  - Sampled with `sample` every 10 ms over 37 nothing-new and 31 `since` reads in P2-L2. The sampled reads took 0.12 and
    0.14 s, as unsampled ones did. Per read:
    - about 12 ms builds the subtitle evidence for the cut judge (`AIInspectionSpeech.subtitled(in:)` from
      `EditCutVerdictAdapter.judge`), even when there is no cut to judge;
    - about 9 ms goes to the snapshots, the subtitle cues' canonical settings among them;
    - 6–7 ms goes to PR 2's canonical form of the project for the fixes' revision (`ProjectVersionFiles.canonical`
      decodes and encodes the whole `TimelineState`);
    - about 7 ms loads the version file for `since`.
  - The subtitle evidence was already in section 12's build. The canonical form is new in PR 2.
  - Evidence: `P2-L2/sample-nothing-new-reads.txt`, `sample-since-step0-reads.txt`.
- **Cold (+0.8 s).**
  - All of it is waiting for inputs: 5.10–5.24 s, against 4.36–5.02 s in section 12.
  - The window transcribed is the same as section 12's: 3.70–6.18 s of the take, 8 words.
  - A sample across one cold read (P2-L5, every 10 ms; that read took 7.4 s while sampled) shows SkyCut mostly waiting
    on the system's speech service. Its own work in that read:
    - the launch's first ffmpeg probe, about 0.5 s (`MediaToolchain.resolveIfNeeded` on the media read queue);
    - language detection and window extraction;
    - hashing, about 0.1 s.
  - Section 12's own first cold read took 5.07 s. The rest is not settled without a PR 1 build measured the same day,
    and the brief allowed one build (`P2-L5/sample-cold-read.txt`).
- **After an undo (×19–54).**
  - The receipt now needs words a second around each new cut side (PR 1's fix round 1: plan section 17, item 18). The
    restored clip's two edges count as new cuts against the read before, so it transcribes 0.5 s and 1 s of its take
    around them. Both edges sit in measured pauses.
  - The recognizer fails on that little speech: "Couldn't confidently detect the spoken language". The words stay
    unverified, and the summary says "Unverified: 1 part(s)".
  - Nothing remembers the failure, so every such read pays it again. That is 4 s on an AI's ordinary delete → read →
    undo → read (`P2-L1/018-u-read-after-undo.json`, `022-w1-read-after-undo.json`).

### 13.4 Time per round

`get_status` → `project.round`, read once the round had ended (a 32-s idle), except P2-L1 B, read before its document
closed. The driver's time is the sum of its own wall times for the same calls; it called one at a time.

| Launch, round | Calls | Phase | Edits | Fixes | `skycut_seconds` | `queued_seconds` | Driver |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| P2-L1 A: the step-0 edit and its reads | 8 | finished | 1 | 0 | 5.7 | 0 | 5.76 s |
| P2-L1 B: warm runs, cases 3 to 5 | 33 | working | 13 | 0 | 22.0 | 0 | 22.12 s |
| P2-L1 C: fixes in request approval | 15 | finished | 5 | 1 | 0.9 | 0 | 0.98 s |
| P2-L1 D: fixes in full access, stale revisions | 21 | finished | 7 | 1 | 1.0 | 0 | 1.06 s |
| P2-L1 E: the word whole again | 14 | finished | 6 | 1 | 5.3 | 0 | 5.36 s |
| P2-L2 A: PR 1's cases | 31 | finished | 10 | 0 | 15.8 | 0 | 15.87 s |
| P2-L2 B: resync in request approval | 14 | finished | 4 | 1 | 1.1 | 0 | 1.15 s |
| P2-L3 A, P2-L4 A: cold, cold with the index | 7, 7 | finished | 1 | 0 | 5.6, 0.6 | 0 | 5.61, 0.65 s |

- SkyCut's own time is 0.01–0.12 s below the driver's, 0.5–8%: the helper and the socket, a few milliseconds a call,
  with `skycut_seconds` rounded to 0.1 s.
- `edits` counts every changing call, the apply and the undos included; `fixes` counts those applied. No call waited for
  its turn.
- The 30-s idle tail is left out, as section 10 of the plan says. Rounds read between cases add up the same way (`rounds.json`).

### 13.5 False alarms, misses and odd things

1. **The read after a resync fix offers to undo it** (Fail, P2-L2). Fixed in round 2d (plan item 102).
   - After f1 put the voice back (A2 28.45 → 28.25 s), the next rolling read compares with the drifted state that its
     baseline holds.
   - It reports "1 picture(s) out of step with their sound" and "A2 sound −0.200 s", and lists a ready resync back to
     28.45 s: "slides the sound back in step with its picture, as before the round".
   - In full access the AI applies ready fixes without asking, so it would put the sound out of step again, and the read
     after would offer the reverse: a loop.
   - Cut fixes don't loop: a cut in the pause is clean, and a faded cut holds its cut fix.
2. **Reads after an undo take 4 s and end unverified, every time** (13.3). Round 2d (plan item 103): from the second such
   read on, 0.1 s; the words stay unverified.
3. **The cut fix rarely reaches this episode's narration** (backlog).
   - Every narration clip carries de-click fades of 11 and 16 ms, and a fix never moves a clip with a fade at either
     edge.
   - A trim keeps the 16-ms fade at the cut, and a split leaves the left piece's 11-ms fade-in. So an AI's ordinary cut
     inside a word gets at most a click fade.
   - The word came back whole only on a piece with no fades, made with two splits.
4. **A clip that didn't move is listed as moved +0.000 s** (case 4). Fixed in round 2d (plan item 105).
   - Linkage moved one A5 effect (sfx_0017) with the picture.
   - The next A5 effect (sfx_0027, 39.665–43.676 s), which stayed where it was, is listed under `moves` with shift 0 and
     two spots: 4 of the 8 s of watch time (`P2-L1/043-c4-read.json`).
   - The effect that did move isn't listed: the picture under it explains its move.
5. **Case 4's "Unverified" names 21 subtitle lines from 1.2 s on** (17 in case 4b), far from the edit at 28.25–33.45 s
   (backlog).
   They are lines whose speech has no word data.
6. **The read after a click fade repeats the cut on speech and the clipped word** (backlog). The fade changes the edge,
   so the cut counts as new again. The read doesn't say what was fixed; `round.fixes` in `get_status` counts it.
7. **A word doubled where two transcribed windows meet.** Fixed for new merges in round 2d (plan item 106); a words file
   merged before keeps its doubled word until those words are recognized again.
   - After windows 1.288–3.703 s and 3.703–6.177 s, the index for the step-0 take holds "the" twice: 3.548–3.668 and
     3.683–3.803 s (`P2-L1/words-at-end`).
   - The verdict on the cut inside "ground." names "the", not "ground.".
8. **`open_folder` scans the folder on the main thread** (`AIMediaScan.scan` in `AIProjectTools.openFolder`). With
   macOS's access prompt pending, the app froze in `open()` until it was stopped. The aborted launch's own stall log
   shows it. This predates the receipt; for the backlog.

### 13.6 The person's watch time (the spots' total)

| Edit | Section 12.4 | Now |
| --- | --- | --- |
| The step-0 delete | 3.97 s | 3.99 s |
| The cut inside "hurricane" | 3.44 s | 6.30 s: the stale line and the gap are in the spot now |
| The trim inside "supersonic" | 4.55 s | 5.60 s |
| The narration split | 7.25 s | 0 s: no change now |
| The voice moved 0.2 s (drift) | 34.25 s, inflated | 6.80 s |
| The picture moved 0.2 s with its sounds | 44.75 s, inflated | 8.00 s, 4 s of it for the effect that didn't move |
| The no-op splits | 0 s | 0 s |

### 13.7 Deviations from the brief

- **The commit.** Measured at `ae29cc77`, the final code after fix round 2c, instead of `d83620ac`.
- **The copy's location.**
  - The copy now sits in the user's Downloads folder. Each launch's new identity asked macOS for access to it, on
    screen.
  - P2-L1's prompt was answered with Allow within 2.4 s. `open_folder` waited that long; no measured call did.
  - A second launch's prompt went unanswered, and the launch was aborted.
  - P2-L2 to P2-L5 read an APFS clone of the copy in the scratch folder: the same files, with the paths rewritten in
    the template. The runner now refuses a copy under Downloads.
  - The access P2-L1's identity was granted stays in macOS's privacy list. `tccutil` can't remove it now that the
    bundle is gone.
- **Two aborted launches**, not counted: the MCP socket's path under the copy was over 104 bytes, and the unanswered
  prompt. The run root moved to the temporary folder.
- **Scratch apps left running.** The runner's clean-up matched the apps' paths as `/var` while they ran from
  `/private/var`. P2-L2 to P2-L4 ran with the earlier launches' apps still running: hidden, idle, 130–195 MB each.
  They were stopped by process id at 19:10, and the runner was fixed.
- **The person at the Mac.** They were active (idle under 60 s) during P2-L1, P2-L4 and P2-L5. The coordinator said to
  go on, hidden and one launch at a time.
- **Additions:** the word-whole case ("ground."), the resync case, and the sampled phases (P2-L1's last 5 s, P2-L2's
  last 10 s, P2-L5).
- **Not run:** `inspect_video`, the release build, the checks.
- **Where everything is.** The driver and the per-call results are in the coordinator's working folder for this run:
  `receipt-step0/pr2` and `receipt-step0/results-pr2-P2-L1` to `-P2-L5`. The aborted launches are in
  `results-pr2-aborted-*`. The copy's project file is back to the template and it holds no word index; the indexes the
  receipt wrote are kept in each launch's `words-at-end`.
