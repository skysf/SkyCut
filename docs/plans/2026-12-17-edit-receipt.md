# Edit receipt: what an AI round changed, checked from the timeline

> Status (2026-12-17): plan. The user approved the list it details. Codex reviewed this plan once (gpt-6.2-sol at xhigh, the
> user's call: at most once). It said "revise first", and all 13 findings are worked in (section 16). PR 1 is implemented
> on branch feat/edit-receipt (where its code differs from this plan: section 17); PR 2 part A (who made each change,
> hands-off ranges, the fixes) on feat/edit-receipt-2 (section 17 items 48–58), part B (the popover, its spots) there too
> (items 59–69), with its fix rounds 1a (items 70–75) and 1b (items 76–82, time per round included); the rules they settled live in
> [the edit receipt](../architecture/edit-receipt.md).
> What it covers: block 1 of the work decided on 2026-12-17. After a round of AI edits, SkyCut tells the AI, and later the
> user, what changed:
> - which words were cut, added or clipped;
> - whether every cut is clean;
> - whether picture and sound are still in step;
> - what needs a person's eyes;
> - that everything else is provably unchanged.
>
> It also covers:
> - the shared Foundation-only module this starts;
> - the word index stored with the project;
> - a fix for `undo round=true`;
> - fixes that keep the words, and the user's view;
> - time per round.
>
> What it does not cover:
> - our own forced aligner (next);
> - code shots reporting their moments, and frame-range re-renders (block 2, WhyWithSky);
> - retakes and swapping takes (block 3, talking heads);
> - recording camera and phone with the screen (to-do MCP-104);
> - landscape plus portrait from one cut (MCP-105).

## 1. Why

- **The user's core content** is talking-head video (口播): one long raw take of 10 minutes or more, 1080p to 4K, often
  60 fps, with mistakes, retakes and pauses.
- **The top pain**, in the user's words: after speech is cut or changed, they re-watch the whole video to check that the
  picture, the speech and the lip sync still line up. They want that automated, not just flagged
  (「我们肯定希望都自动化，节约人力」).
- **The research behind this block** found that the defensible gap is revising and verifying, not generating. An agent that
  makes a whole video alone still has to re-render and re-check everything after each change. In Adobe's survey, 47% of
  creators abandoned a project, and 27% of those because they "couldn't change one part without redoing the rest".
- **Time per revision** is where SkyCut wins:
  - the footage stays on the Mac;
  - only what changed is checked;
  - the person watches a few spots instead of the whole film.

  That saving grows as the AI makes more rounds, so model progress doesn't wear it away.
- **WhyWithSky benefits at once.** In the 12-12 episode, 18 subtitles were retimed by hand and one voice-changed shot at
  00:28 needed a lip-sync look.

## 2. The user's decisions (2026-12-17)

1. **What to build first:** "shots that answer questions" plus "change one thing, the rest provably unchanged". Order: this
   shared foundation (word index and per-round receipt), then the WhyWithSky branch, then the talking-head branch.
2. **"The rest unchanged"** means content and sync are unchanged and the user's own manual tweaks are kept. Shifting
   earlier because earlier content was removed does not count as moved.
3. **Fixes:** a fix that keeps the heard words unchanged is applied automatically and logged. A fix that changes content is
   left to the AI and listed. A place the user changed by hand is never touched by an automatic fix. Whether the AI asks
   first follows the permission mode. Full access doesn't ask, because 「用户这么选择，就是相信我们，想省力」. Request
   approval asks once.
4. **Words:** the receipt starts on Apple's word timings. Our own aligner comes right after, instead of our own recognizer.
5. **Windows:** a Windows version is likely later. New logic goes into a shared module that Windows can use (Foundation
   only, fed plain values), and Apple frameworks stay behind thin adapters.
6. **Time:** time is one of SkyCut's winning advantages. Time per round may not get slower, like export speed.
7. **Process** (AGENTS.md 「合并与分支」):
   - one PR per block that can go live alone, with several commits;
   - Claude Opus 5.5 at max writes, and Codex gpt-6.3-astra at xhigh reviews;
   - at most three fix rounds per problem.

## 3. What the receipt says

One receipt answers "what changed since my last look?" for one project. Each item names a timeline time, so the AI can
`look` or `listen` there and the user can jump there.

| Item | What it reports |
| --- | --- |
| Output | Changes to the whole film: canvas, frame rate, length (an explicit black ending included), master volume or mute, a track's fader, mute or hiding, the order of layers. |
| Words lost | Words heard before and not now, per playback (a passage heard twice and cut once counts), grouped into passages with their timeline times before. |
| Words added | Words heard now and not before (a retake moved in, a clip added). |
| Words clipped | A word that a cut now splits, with the cut judge's verdict on the original position. With speech confirmed it is "clipped"; otherwise "maybe clipped". |
| Words unknown | Heard spans with no trusted word data, given as file and source range (removed material included), so `transcribe` can reach them. Never reported as clean. |
| Cuts | Every exposed edge this round made or moved, on every audible track: between runs, at gaps, and at the film's start and end. The verdict is in a pause, on speech, on other sound, or unverified, plus a click hint and a frame-exact suggestion when on speech. |
| Sync | A picture and its own sound (paired before the round) whose mapping changed: offset or speed, by how much. A deliberate J/L cut is not drift. Ambiguous pairs are "unverified". |
| Replaced sound | Spots where a picture that had its own sound now plays other sound (voice change): the lips need a person's look. Ambiguous cases are "unverified". |
| Subtitles | Cues inside an edited span whose text no longer matches the words heard there. |
| Frame rate | Material added this round whose frame rate doesn't fit the project's (for example 29.97 or 25 into 30). |
| Unchanged | Proof for everything outside the edited spans: runs matched in order, with the same file, source range, settings and pairs, and shifts explained by edits before them. |
| Spots | The edited spans and findings as short time ranges (1 s before and after, merged), in order. At most 12 are shown, and the receipt says how many more there are. |
| Fixes | Fixes that keep the words unchanged, ready to apply in one step (PR 2), and later the ones applied. |

The receipt also says:
- what it could not check, and why;
- which word-index revision it used;
- how long it took;
- a `next_step`.

## 4. Definitions

### 4.1 Snapshot

A snapshot is the timeline as plain values, built from `TimelineState` by an adapter in the App. It holds:

- **Output properties:**
  - canvas and frame rate;
  - output length (including `minimumDuration`, the explicit black ending);
  - master volume and mute;
  - each track's fader, mute and hidden state;
  - layer order.
- **Sound runs.** The adapter feeds the raw `TimelineState` to `AudioEngineConfig.make(from:)`, which expands transition
  handles itself. Each segment carries its effective gain (master, track, clip, curve), so a muted master or a track at 0
  means "not heard". This is the engine's own list of what plays. `SubtitleAudibleClips` ignores faders and is not used here.
- **Picture runs** from the render copy (`expandingTransitionHandles`), with hidden and visible state.
- **Subtitles, texts, shapes and filters** in canonical form.

A **run** is one stretch of one asset on one track. Pieces join into one run only when all of these hold:
- they are continuous on both axes, source time and timeline time;
- they have the same speed and settings;
- their rendered edge at the join is neutral: no fade, transition or cut-sound offset there;
- they have the same link relations, compared as which pieces are linked, not as raw group ids, because splits mint new
  ones.

So a split that changes nothing is not a change. A split that adds a fade at the join is.

**Asset identity.** The asset key is the media's content identity (section 5.1), not its path, so a relink or rename
mid-round is not a change.
- A still uses its PNG.
- An upscaled clip uses its original file plus `upscale.sourceOffset`.
- A web-motion clip uses its page fingerprint; its movie path is disposable.

**Settings** are a clip's fields other than its id, timeline start and source window, compared in canonical form: decode and
encode, as `ProjectVersionFiles` does. Derived and temporary fields don't count: re-probed `info`, `needsStillConversion`,
render holds.

### 4.2 Unchanged, moved and reordered

- Per track, the runs before and after are matched one to one and in order: a longest common subsequence over asset,
  source range (within 0.0005 s), speed, settings and link relations. Ties go to surviving clip ids.
- A matched run is **unchanged**. Its timeline shift must be explained by the edited spans before it on the same track
  (content or gaps removed or inserted there). Explained shifts are counted as moved, not as changes (decision 2). An
  unexplained shift is a change.
- A run that is not matched is removed, added or **reordered**. Two runs swapped keep their sources and settings, and are
  still a change, listed with their times before and after.
- An inserted or removed gap is an edited span.
- A run whose heard range changed only because a neighbour's transition handles changed is "changed by its neighbour". It
  is listed with the neighbour.

### 4.3 Pairs and sync

- **Pairs are found before the round.** On the "before" snapshot:
  - a picture and its own sound under linkage rule 13 (`LinkagePartnerSound.picture`: same link group, an audio-only clip
    of the same file, same speed, anchors within 0.0005 s);
  - pictures and audio-only clips of other files in the same link group, such as a screen recording's mic.

  Each pair is then followed to its descendants in the "after" snapshot through the run matching. That way a pair that
  drifted is still recognised: once the sound moves 100 ms, rule 13 no longer matches it.
- **Drift.** Over the overlap, compare the mapping between the two source times: the offset at the start of the overlap and
  the slope (speed ratio). Drift means the offset changed by more than 0.0005 s, or the slope changed.
- **Not drift.** A deliberate J/L cut (`CutSoundEdges`) moves an edge and keeps the mapping, so it is not drift.
- **Replaced sound.** Before the round, a picture's own sound was heard. Now it is not heard over the overlap, and an
  audio-only clip of another file in the same link group is heard there, as a voice change lands (`VoiceChangeLanding`).
  The receipt lists that span as "needs a look". When lineage or overlap is ambiguous (for example a linked background
  stem, or a voice that starts 100 ms early) it says "unverified".

### 4.4 Words

- **One revision.** Each receipt freezes one revision of the word index and uses it for both snapshots.
- **Heard.** A word is heard when its raw midpoint (source time) falls inside a heard source range. This is the existing
  midpoint convention; the estimated onsets that subtitles use are deliberately early. Words are counted per playback:
  when the same source passage is heard twice, deleting one playback loses its words.
- **Clipped.** A cut whose position falls inside a word's raw span, judged by `AICutCheck.side` and `speechJudged`. The
  verdict on the original position is kept apart from any suggestion.
  - Verdict "on speech": the word is "clipped".
  - "Quiet spot" or "on sound" over a word: "maybe clipped".
  - Never "clean" without measured evidence.

  Raw word times can be early by 0.1–0.3 s (the 2026-10-14 case), so the sound decides, not the word times alone.
- **Unknown.** A heard range without trusted word data, listed with file and source range. On macOS 15–25 a word index
  carried in from another Mac is used; only new recognition needs macOS 26.

### 4.5 Cuts and clicks

- **What counts as a cut:** every exposed edge on an audible track that this round created or moved. That is the boundary
  between runs, a head or tail next to a gap, and the film's start and end. It covers every track, as `inspect_video`'s
  sound checks do; `listen cuts=true` covers V1 only.
- **Verdicts and suggestions** come from the same judge as `cut_speech` and `listen cuts=true`, so the three never
  disagree.
- **Seam tolerance.** Export and the audio engine treat a 10 ms gap with opposite comparisons (`>` versus `<`). The adapter
  uses one helper that mirrors each pipeline's own rule. Picture frame boundaries and sample boundaries are compared
  separately.
- **Click hint.** The audio engine doesn't de-click: a segment with no fade starts at full volume on its first sample. A
  hard edge with no fade or crossfade is a click hint when either side is above −45 dBFS in the 5 ms next to it, read from
  the source samples (`WaveformDetailCache`). It is a hint, not proof. The receipt gives the levels so the line can be tuned
  on real takes.

### 4.6 Tolerances

| What | Tolerance | Why |
| --- | --- | --- |
| Source range, anchor and offset equality | 0.0005 s | the linkage epsilon (`TimelineLinkage.epsilon`) |
| Seams and gaps | each pipeline's own 10 ms rule (`mainGapTolerance`, export `>`, engine `<`) | so the receipt agrees with what renders |
| Cut positions and suggestions | frames through `FrameGrid` (applied in the adapter) | project-frame-rate.md constraint 7 |
| Clipped word | any cut inside the raw span, plus the judge's verdict | above |

### 4.7 What the receipt may claim

- **"Unchanged"**: only for runs matched in order, with explained shifts and unchanged pairs.
- **"Clean" for a cut**: only for a pause verdict from measured levels.
- **"Unverified"**: wherever an input is missing or ambiguous: no trusted words, levels not ready, an unclear pair.
- **Missing pieces are named.** A receipt with unverified parts says so in its summary line. The default is never "clean".

## 5. Where the data comes from

### 5.1 Word index, stored with the project

**Today.** Word transcripts are a per-Mac cache, `TranscriptSidecarStore` in `~/Library/Caches`:
- keyed by absolute path, bytes and duration;
- 64 MB with LRU eviction;
- one locale per file;
- only the ranges in use get transcribed (`TranscriptHarvester`).

Copying or moving media loses the cache, and a replaced file with the same path, size and duration can't be told apart.

**New: a word index next to the project**, at `<project folder>/SkyCut/Words/<content hash>.json`.
- **Content hash.** SHA-256 of the whole file. It is computed once per file in the background (through `MediaReadQueue`)
  and remembered on this Mac per path, inode, device, size and modification time. It is computed again whenever one of
  those changes. A Python test can compute it too.
- **File format.**
  - It has its own schema version.
  - It holds entries per locale, so a second language doesn't overwrite the first.
  - Each entry has its covered source ranges and its words (text, start, end, confidence), plus the recognizer and its
    config version.
  - Merging follows `TranscriptLedger.merge`, which stays in SrtFlowCore as the one copy of that rule.
- **Writes merge; they never overwrite.**
  - One serial writer per destination file, off the main thread, does read, merge and atomic replace.
  - Compatible coverage merges; incompatible entries are kept.
  - Every write is bound to the document and the save target it captured when it started. A late write never lands in
    another project's folder.

  Several projects in one folder share the files; that is the point, because the media are the same.
- **Save As** carries the words files with the motion files' machinery. Unlike a motion movie (immutable, skipped when the
  destination exists), a words file merges into an existing destination file.
- **No project format bump** for words: the project file doesn't reference them, and they can be rebuilt by transcribing.
- **The old cache is not trusted by the receipt.** It cannot prove the file is unchanged.
  - When the index lacks coverage, a receipt job transcribes the needed ranges (macOS 26, about 30 s per 10 minutes of
    speech on an M1).
  - That job writes both the index and the old cache, so `transcribe`, `cut_speech` and `listen` behave as before.
  - Reads never write words. Only the harvester and that job do.

### 5.2 Never blocking other calls

- **On the line, then off it.** A `changes=true` call freezes its inputs on the project's line (the snapshot values and the
  word-index revision) and gives the line back at once.
- **Analysis runs off the line,** through `AIJobs` and `MediaReadQueue`: levels (a cold file may need up to 40 s), the cut
  judge, hashing, missing words.
- **The 25 s budget** counts from the call's arrival, before queueing, as for a slow `look` (`AILookCall`). Past it, the
  answer is a job for `get_job`.

## 6. Architecture

```
App (Mac)                                               SrtFlowShared (Foundation only)
TimelineState ── EditSnapshotAdapter ─────────────────▶ EditSnapshot ──┐
AudioEngineConfig.make ─▶ heard segments ─────────────▶ runs           │
word index (frozen revision) ─▶ WordIndexAdapter ─────▶ words ─────────┼─▶ EditReceipt.make(before:, after:, words:, cuts:)
levels + AICutCheck.side ─▶ CutVerdictAdapter ────────▶ CutVerdict ────┘      │
                                                                              ▼
get_timeline changes=true (PR 1) · fixes applied in one step, banner (PR 2) ◀── receipt values
```

- **The module.** A new target, `SrtFlowShared`, Foundation only and with no dependencies. It starts the shared module the
  Windows plan needs. It holds:
  - the snapshot types;
  - run building and in-order matching;
  - pairs and drift;
  - the heard-word logic;
  - the cut list and the click rule;
  - receipt assembly and its JSON.
- **No second copy of a rule.** The module takes values that are already frame-aligned and ledger-merged.
  - `FrameGrid` and `TranscriptLedger` stay in SrtFlowCore, applied by the adapters.
  - SrtFlowCore still imports Darwin, CoreGraphics and NaturalLanguage. Once the Windows plan's step R1 makes it
    Foundation-only, the module may depend on it.
- **Adapters** live in the App, in a few named files. Hashing (CryptoKit), file identity, the engine's segment list and the
  existing cut judge stay on the Mac side; their results cross into the module as plain values. `AICutCheck` and
  `AISpeechCutPoints` move into the module only with the Windows work, because `cut_speech`, `listen` and `inspect_video`
  share them.
- **Import guard.** A new scan guard, `checks/shared-module-imports.sh`, fails when:
  - a file in `Sources/SrtFlowShared` imports anything but Foundation;
  - a file uses `#if os(...)` or `canImport` of an Apple framework;
  - the target gains dependencies.

  It goes red on an empty scan, and it ships a `--self-test`. It is a proxy for portability. The real proof, a build on
  another platform, comes with the Windows work (step R1): a workflow change can't go through the merge slot.
- **Checks.**
  - A `SrtFlowSharedChecks` executable, in the style of `SrtFlowCoreChecks`, goes in the emptiest of shards 2–5, as
    `checks/check-all-shards.sh` requires.
  - Check scripts that compile App files importing the module must build `SrtFlowShared` first and link its objects, as 31
    scripts do for SrtFlowCore.
  - Full-App checks already take `Objects.LinkFileList`.
  - Keeping the adapters in few files keeps that list short.

## 7. How the AI gets it (PR 1)

- **Where.** `get_timeline` gains `changes=true`. Its default answer doesn't change. With `changes=true` it returns a
  `changes` object, or a job, documented in its own guide section. The call is read-only, starts no round, writes nothing,
  and queues on the project's line only to freeze its inputs.
  - Why not a new tool: the catalog has about 1.6k units left of its 100,000 budget, and the MCP docs prefer a parameter or
    a result field.
  - Why not a field on every changing result: that costs main-thread time and tokens on every call, and misses jobs that
    land later.
  - The PR measures the live catalog and the instructions, and updates the vocabulary and guide fields.
- **Rolling baseline.** It is kept per session and per document generation, in memory like the round snapshot.
  - **Captured** before the first committed change of the project in that session. That is hooked where changes commit, so
    jobs that land outside a router call (voice, upscale) count too.
  - **Advanced** only by a completed receipt, and only to the exact "after" state that receipt compared. It moves forward
    only: a receipt that finishes after a newer one doesn't move it back. A failed or unfinished read doesn't move it.
  - **After a restart** there is no baseline, and the answer asks for `since`.
- **`since=<version id>`** is an explicit comparison with a saved version, for example a round's `before_round_version`. It
  leaves the rolling baseline alone. The id is checked against this project's version store. An unknown or pruned id gets
  an error that lists the versions there are.
- **Guide.**
  - `skycut_guide topic=get_timeline` gets a "changes" section, and the undo and `inspect_video` topics point to it.
  - The server instructions gain "After a round of edits: get_timeline changes=true", and keep the review line for
    `export_video preset=quick_review`.
  - The workflow it teaches: edit, read the changes, apply the ready fixes (PR 2), fix what is listed, then report to the
    user with the spots to watch.
  - Wording moves into the guide; no limit rises (mcp-guide.md item 17).

## 8. Fixes that keep the words (PR 2)

Decision 3 applies: SkyCut applies these fixes automatically, and the permission mode decides whether the AI asks first.
Codex's review showed that an idle timer is a
reporting boundary, not a safe moment to edit. Calls can outlast it, voice jobs land outside the router, and a gesture can
hold a snapshot. So SkyCut never edits on a timer. The receipt carries the fixes, and one revision-checked path applies
them.

- **What qualifies.** The receipt lists, for its frozen "after" revision, only fixes that leave every heard word unchanged:
  1. A word the round clipped: move that cut into the pause that keeps the word whole. The move stays within the judge's
     0.3 s reach, and is allowed only if no other word changes state.
  2. A click hint at a hard edge: the shortest fade the audio-fade clamp allows on that edge (target 10 ms). Never a
     crossfade, because that would extend source windows.
  3. A paired sound that the round put out of step, with no deliberate edge offset: put the mapping back as it was before
     the round.
- **Who applies, by permission mode** (user, 2026-12-17). The AI applies with the receipt's revision token, through a
  parameter on an existing changing tool: `edit_clips apply_fixes=<revision>` is the candidate, depending on the catalog.
  - **Full access:** the AI applies the fixes right after reading the receipt, without asking. The result and the receipt
    say what was fixed.
  - **Request approval:** the apply call answers `needs_confirmation` with the list (the existing confirm flow). The AI asks
    the user, then applies with the `confirm_token`.
  - **The user**, in either mode, can apply them with "Fix these" in the AI banner.

  All three take the same path.
- **Checks just before the commit:**
  - the project still equals that revision (canonical form);
  - no job is landing on it;
  - no live gesture or edit is open;
  - Stop is not pressed;
  - it is the same document.

  If anything differs, nothing is applied and the answer says to read the changes again.
- **Dry run.** The whole settled transaction (magnet, linkage, cut-sound planning) runs on a copy first. It is diffed with
  the shared snapshot code. A fix that would change anything beyond its own span, touch a hands-off range, alter the other
  seam, or change a word's state is dropped and reported.
- **Commit.**
  - The state before is saved as a version.
  - The fixes apply as one undo step of their own, named so the user sees it.
  - They are listed in the receipt and in the banner.
- **Hands-off ranges.**
  - Each edit is marked at commit with where it came from. AI calls through `AIUndoGrouping.step` are the AI's, and
    everything else is the user's.
  - An edit the user makes by hand after an AI round is diffed with the shared snapshot code, and its ranges (asset plus
    source range) become hands-off for every automatic fix.
  - The ranges are stored in the project file with a format version bump (to 42). An older SkyCut would otherwise drop them
    silently and let a later fix touch the user's work (video-edit-project-file.md, version rules).
  - The AI can still change those places when the user asks.

## 9. What the user sees (PR 2)

- **Where.** The AI banner's popover (`AIActivityDetails`) already shows "made N changes" and "Undo This Round". It gains
  this round's receipt:
  - one line of counts: changed, fixed, needs a look, unverified;
  - a short list of times and reasons, where a click jumps there;
  - "Fix these" while ready fixes remain;
  - "Watch only these spots".

  There is no new toolbar button, so the toolbar order guards don't change. The popover keeps the latest receipt until the
  next round starts. Nothing opens by itself.
- **Watching spots.** A small controller plays the spots one after another: start 1 s before, stop 1 s after, then the next.
  - The stop comes from the master clock's own tick, as at the end of the timeline, not from a view subscription.
  - Every jump is a positioned start, so the sound never runs ahead of a placed picture (playback-start.md).
  - Scrubbing, Play, Pause or any edit ends the list.
  - Long-GOP spots may take about 0.6 s to start; optimized media helps.
- **Pictures.** The popover is rendered off-screen in English, Chinese and Spanish, and the user approves the pictures
  before the PR goes to review. Localization and preview-perf duties apply.

## 10. Time per round

- **What is measured:** SkyCut's own time in a round (`AIRoundTime`), as wall time: each AI call on the project counts for
  the round that was working when it got its turn (none when no round was), from that turn to its result, while that is
  still the project's round; each job counts for the round that started it (the same owner as the call that started it),
  its attempts only (a download tried again counts from its own start), whenever it lands before the next round starts;
  overlapping calls and jobs count once. A call's wait for its turn is kept apart: the seconds in which the round's calls
  only waited and nothing of it ran. The AI's thinking and the 30 s idle tail are left out.
- **Where it shows:** `get_status`'s project info, `round`, for the project's latest round that began, until the next one
  begins (none before the first; opening the open project again keeps it; another file opened into the window has none until
  its first change, which begins one): `phase`, `edits`, `fixes`, `skycut_seconds`
  and `queued_seconds`. The receipt reports its own time, split into freezing, analysis and waiting for inputs.
- **The rule:** time per round may not get slower, like export speed. A change that adds work to a changing call or to the
  receipt shows before and after numbers from the step-0 scenario in its PR.
- **Guard:** a pure check in `SrtFlowSharedChecks` builds a receipt for a synthetic two-hour timeline: 2,000 segments,
  20,000 words, 200 cuts. It must finish within a generous budget (1 s on a CI runner). That catches complexity mistakes
  without a flaky wall-clock ratchet.

## 11. Step 0: the baseline

The test material is a copy of the WhyWithSky episode "What If Earth Stopped Spinning for One Second" (5:01): the project
and only the media it references, in a scratch folder.

1. A scratch build runs hidden, as `scripts/check-e2e.sh` stages one, driven by a scripted MCP client, so no AI quota is
   used.
2. One edit: delete one narration sentence.
3. Two jobs are timed separately, because they are not the same work:
   - **Seam review.** Today: `listen cuts=true`, plus the AI's `look` and `listen` at each cut. After PR 1:
     `get_timeline changes=true`.
   - **Delivery checks.** `inspect_video` with `get_job`, which also samples pictures and the mix. The receipt doesn't
     replace it.
4. Each step records queue time, compute time, the wall time of overlapping jobs, and the time a person would watch: the
   whole film today, the spots after.
5. Three cold runs and three warm runs.

Results go into a report in `docs/reports/`. The target of under 1 s for a warm receipt is to be measured, not assumed.
`inspect_video` loads the laptop for minutes, so the user is told before it runs.

## 12. PRs and commits

### PR 1: the AI reads the receipt

It writes no timeline: only word index files, and the undo fix.

1. This plan.
2. **Fix: `undo round=true` after the round ended** (Codex confirmed it).
   - **Cause:** the router calls `beginIfNeeded` for `undo` before dispatch. After 30 s without a call the round is
     finished, so that call starts a new round, replaces the snapshot and zeroes `changeCount`, and `undoRound` answers
     "nothing from this round to undo". The banner's button calls `undoRound` directly and works.
   - **Fix:** `undo round=true` starts no round and isn't counted as a new change.
   - **Checks:** a bugfix doc, and a regression check through the router path, red before the fix. It also covers a
     second undo and a replaced document.
3. The module `SrtFlowShared`, its checks executable, the import guard with its self-test, and the `check-all` wiring.
4. Snapshot: output properties, runs, in-order matching, moved and reordered, explained shifts. Pure checks.
5. Pairs and drift, and replaced sound. Pure checks.
6. Words: per-playback heard words, lost, added, clipped, maybe clipped, unknown. Pure checks.
7. Cuts: exposed edges, seam rules, verdict values, the click hint. Pure checks.
8. The receipt: what it may claim, spots and the overflow count, the JSON, and the two-hour performance check.
9. Adapters: the snapshot from raw state, `AudioEngineConfig` segments, words from a frozen revision, verdicts through
   `AICutCheck.side`, content hashing, and the check scripts' build and link lines.
10. The project word store:
    - `SkyCut/Words` with its schema version and entries per locale;
    - the serial merge writer bound to its target;
    - the Save / Save As carry, and the receipt's transcription job;
    - the project-file doc.
11. MCP:
    - `get_timeline changes` and `since`, the rolling baseline with its capture at commit, and the off-line analysis with
      its job path;
    - the guide section, the instructions line, and the catalog measurement.
12. The E2E scenario, with deterministic speech-like media: tone bursts as "words" between measured pauses, and a word index
    seeded to match. Seeded defects that must be caught:
    - a deleted sentence;
    - a cut inside a word;
    - a picture moved without its sound;
    - two runs swapped;
    - a master mute;
    - one of two repeats deleted.

    Also:
    - zero changes for a split that changes nothing, for a save and reopen, and for a relink;
    - unknown coverage reported;
    - spots beyond the cap counted.
13. Docs: `docs/architecture/edit-receipt.md` (contracts, tolerances, what may be claimed, the manual regression list), and
    index lines in the last commit.

### PR 2: fixes and the user's view

It writes timelines.

1. Origin marked at commit, and hands-off ranges with the format bump.
2. The fixes in the receipt, and the revision-checked apply path with the dry run (the AI's parameter and the banner's
   button).
3. The banner popover, spot playback, localization, perf wiring, and rendered pictures for the user's OK.
4. Time per round in the round info.
5. The step-0 scenario again, and a report.

### Reviews

- Codex gpt-6.3-astra at xhigh reviews each PR commit by commit.
- Both PRs count as data under the review rules: the undo fix restores timelines, the word store writes files, and PR 2
  edits timelines. So their fix rounds go back to Codex. Fix rounds are classified from their diffs.
- At most three fix rounds per problem.

## 13. Acceptance

- **PR 1, E2E.** Every seeded defect in item 12 is caught, and nothing outside the edited spans is reported. The no-op edits
  report zero changes.
- **PR 1 on the WhyWithSky copy.** The step-0 edit (one A1 narration sentence deleted without a ripple, step 0 section 3)
  returns:
  - its words, lost;
  - the orphaned subtitle line, now over music and an effect only, as no longer matching the words heard;
  - the A1 gap: 2.63 s with nothing heard on A1 where 0.656 s were;
  - no new cut (both neighbours' edges met silence before and after);
  - "unchanged" for the rest.

  Then compare with the step-0 numbers, warm and cold. (Acceptance 2026-12-17, report section 12: the words, no new cut
  and the rest held; the orphaned line and the gap were missed, fixed in fix round 1.)
- **macOS 15–25.** With no carried index, the receipt answers with sound-only verdicts and says that words need macOS 26.
  With a carried index, it uses that index.
- **Guards.** Every new guard is reverse-verified: break it, see red, restore.
- **PR 2.**
  - A round that clipped a word: the AI applies the ready fixes, the word is whole again, and one undo step takes it back.
  - In request-approval mode the apply call asks first. In full access it applies and reports.
  - A fix whose revision is stale applies nothing.
  - A hand edit after a round stays untouched by every later fix.
  - The popover pictures are approved by the user.

## 14. Windows

- **Shared from day one:**
  - snapshot types;
  - runs and in-order matching;
  - pairs and drift;
  - heard words;
  - the cut list and click rule;
  - receipt assembly and its JSON;
  - the performance check.
- **Mac adapters, to be written again for Windows:**
  - reading `TimelineState` and the engine's segments;
  - words (Apple's recognizer here; whisper.cpp or our aligner there);
  - sound levels and the cut judge, until it moves;
  - content hashing (CryptoKit here);
  - the UI.
- **Stored data.** The word index lives with the project and is keyed by content, so a project copied to Windows brings its
  words along. That follows the Windows plan's "generated data travels with the project".

## 15. Risks and open questions

1. **Run matching.** Splits, `cut_speech` and freezes make new ids, and splits change edge settings. In-order matching with
   neutral-edge joins is new code; the E2E no-op cases guard it.
2. **Transitions.** A run's heard range depends on its neighbours' handles. It is classified as "changed by its neighbour";
   to be checked on real rounds.
3. **Clicks.** The −45 dBFS line within 5 ms is unproven. It reports its numbers so it can be tuned, and it stays a hint.
4. **Voice change.** Its origin isn't persisted, so lineage is inferred and ambiguous cases say "unverified". A record field
   would need a format bump; not in this block.
5. **A possible latent bug.** Rule 13 compares raw file paths, so a separated sound may stop counting as its picture's own
   after the picture is upscaled. It is backlog B135, to be verified on its own. The receipt's pairing uses asset identity,
   which avoids it.
6. **Catalog.** About 1.6k units are left. If the parameters don't fit, wording moves into the guide; the budget doesn't
   rise.
7. **Subtitle mismatch** is a heuristic: less than half of the letters and digits of a cue match the words heard in its
   window. It is reported only for cues in edited spans, and dropped if it proves noisy.
8. **First receipts on existing projects** transcribe once, because the old cache isn't trusted. That costs about 30 s per
   10 minutes of speech, as a job.

## 16. Review (Codex gpt-6.2-sol at xhigh, 2026-12-17, once; verdict "revise first")

All 13 findings are worked in above:

1. **The undo bug** is confirmed. The fix also skips the change count, and the check covers a second undo and a replaced
   document (section 12).
2. **Matching hid reorders and splits.** Now runs are matched in order, joins need continuity on both axes and a neutral
   edge, and shifts must be explained (4.1, 4.2).
3. **Render geometry missed whole-film changes.** Now the output properties are compared, the engine is fed the raw state,
   all exposed edges count, and each pipeline's seam rule applies (3, 4.1, 4.5, 4.6).
4. **Pairs did not survive drift.** Now pairs are found before the round, compared by offset and slope, and ambiguous cases
   are unverified (4.3).
5. **The judge could miss a clipped word.** Now `AICutCheck.side` and `speechJudged` give the verdict on the original
   position, "maybe clipped" exists, words count per playback, and one frozen word revision is used (4.4).
6. **The asset key could certify stale words.** Now it is a whole-file hash, the old cache is not trusted, and gaps come
   with file and source-range coordinates (5.1, 3).
7. **Save As could overwrite or race.** Now there is a serial merge writer per file bound to its target, a schema version,
   and entries per locale (5.1).
8. **Cold reads could block calls.** Now inputs are frozen and the line released, analysis runs through `AIJobs` and
   `MediaReadQueue`, the budget counts from arrival, and reads write nothing (5.2, 7).
9. **The baseline could skip edits.** Now it is captured at commit (jobs included), advances only after a completed receipt
   and only forward, and `since` is explicit and validated (7).
10. **Idle-time fixes were unsafe.** Now there is no timer, but one revision-checked apply path with rechecks right before
    the commit; the origin is marked at commit, and hands-off data has a format bump (8).
11. **A fix could rewrite neighbouring work.** Now a dry run of the settled transaction comes first, an independent undo
    step and a version are saved, crossfades are not used, and clicks stay a hint (8).
12. **Build and MCP wiring.** Now the build order for check scripts is set, there is no second copy of the frame or ledger
    rules, the import guard is named a proxy, the catalog is measured, and quick_review stays in the instructions (6, 7).
13. **The measurement compared unequal work.** Now seam review and delivery checks are timed apart, with cold and warm runs,
    times split, speech-like fixtures, seeded defects, and the overflow count (11, 12, 13).

## 17. Implementation notes (PR 1, 2026-12-17)

Where the code's facts differ from the plan above:

1. **The catalog had 867 units left, not about 1.6k** (99,133 of 100,000 before PR 1). `get_timeline`'s two parameters, `changes`
   and `since`, add 262 (99,395); the card stays under its 450 characters, the wording sits in the guide's new `changes`
   section, and the instructions grow from 1,115 to 1,160 of their 1,200.
2. **The merge rule is `TranscriptCacheEntry.merge(words:analyzed:)`** (with `TranscriptLedger.normalize`), not a
   `TranscriptLedger.merge`: the word file reuses it.
3. **Click-hint levels come from the whole-file waveform's finest peaks** (64-sample buckets of the source's own samples), the
   same peaks the cut judge reads, not from `WaveformDetailCache` tiles: one read of each file, and the same extremes.
4. **A link relation is what a clip is linked to (pictures, sounds), not its lanes**: a cut's sound that moved to another audio
   lane when it collided keeps the same relation.
5. **Runs compare heard or not, not the exact level**: a clip's own volume is a setting, a fader or the master is an output
   change; a fader moved is not every run on that lane changed. A muted master (−60 dB is true silence) still loses every
   word.
6. **"Created or moved" cuts are judged by material**: an edge is old when the same material met the same way before (that run
   end against that run start, or against silence), wherever it sits now, so a film end that only moved earlier is not
   judged again.
7. **The rolling baseline is per project document, not per AI session**: one in memory per open project and document
   generation, like the round's snapshot; every session reading that project's changes moves it.
8. **Save As carries words in the project file writer**, after the project file is written (`ProjectWordIndexing.carry`), not
   inside `VideoEditProjectIO.save`: the checks that compile the project file code on its own stay free of the word index.
9. **The receipt reads one entry per words file**: the one covering the most source seconds (the newest on a tie).
10. **The receipt's transcription job runs inside the receipt's analysis** (so past 25 s the whole read is a `changes` job),
    through the shared transcription slot, only when that slot is free (otherwise the words are unverified and the note says
    to read again). Checks turn it off with `SRTFLOW_RECEIPT_TRANSCRIBE=0` (no speech model download on a runner).
11. **Subtitles are checked where their heard words changed this round**, not only in edited spans: a cue left behind over
    sound that moved sits outside every edited span.
12. **An edit on one side only is placed where its content was**: a delete without a ripple keeps its own time as the spot.
13. **An upscaled picture's tier is a picture setting** (its identity stays the original's).
14. **New**: an AppDataFolder store `contentHashes` (`Caches/SrtFlow/ContentHashes`) for the hash memo, a `MediaReadQueue.hashing`
    queue, and a job kind `changes`. `get_timeline changes=true` answers the changes object only, not the timeline.
15. **Check scripts**: no script that compiles App files on its own needed SrtFlowShared's build and link lines; only full-App
    builds compile the adapters. The App side is checked by the new full-App `scripts/check-edit-receipt.sh`.
16. **Not in PR 1**: the step-0 rerun and the WhyWithSky acceptance (section 13) wait for the PR's review build.

Fix round 1 (Codex CXRCPT1 and the WhyWithSky acceptance, report section 12), where the code now differs from sections 3-7:

17. **A shift is explained only by material removed or added before it on its track, or by V1's picture under it**
    (linkage carries what sits on a shot). A gap that only grew or shrank explains nothing: those runs come back under
    `moves` with the edges that moved, and the spots mark the edges, never the whole gap. Holes that removed or added
    material opened or closed between two runs that stayed (V1's picture, sound tracks) come back under `gaps`.
18. **Only `in_pause` is clean.** `file_edge` (the judge's name for a cut within one frame of the file's edge) is checked
    by the word times like any unmeasured side. The index must cover a second around each new cut's side, else those
    words are unknown and transcribed first. Each edge before stands for one edge after (with its fades and transitions);
    a join inside one continuous stretch of a file is no cut.
19. **Lineage first** for pairs and repeated words: the runs keeping one of a run's clips, else the run matched to it,
    then runs of the same source nobody else lives on in. A pair whose two runs live on but no longer share a link group
    is `unlinked`.
20. **Every stored field is classified** (`EditSnapshotFields`), and a picture edge carries the transition's kind and the
    entrance or exit; both subtitle tracks, each cue's hiding and the subtitles' look are compared; numbers compared before
    they are printed; the layer order by lane ids.
21. **Each side's media are resolved from the files it was taken with** (identities stat'ed with the baseline and with the
    frozen "after"); for `since`, a file changed after the version was saved is unproven; a digest is never given for a
    file that changed while it was read; the waveform readings carry their file's identity. Unproven runs are never
    counted unchanged.
22. **Words are never destroyed and never borrowed**: only a missing file starts empty; a Save As carry only fills gaps
    (and follows in the background for media not hashed yet); the receipt's transcription is trusted (no cached range
    counts) and stores words only for the file it read; each harvested window goes alone, bound to the projects and file
    version of its read.
23. **Off the main thread, and retried rather than skipped**: the word scan, the cut judge and the cache writes; a read
    whose words a later read can get (a busy slot) keeps its baseline; a cancelled read stops only its own
    transcription; `since` writes nothing.
24. **`suggested_source_in` / `suggested_source_out`** per side, as the other tools name them; the guide says the
    baseline belongs to the project (any read, any session, moves it).
25. **The E2E suites keep their 300 s limit**: measured, the receipt adds about 6 s to the MCP suite's 94–115 s.
26. **Left as they are** (recorded here, not redesigned): identical repeated takes can still be matched across their ids
    by the in-order matching (its ties are local), so a moved twin may be listed as the other one moving (pairs and words
    follow lineage and stay right); a word whose midpoint is past a cut counts as lost and as clipped (both are true: a
    fragment stays audible); the receipt job's cancellation and a real recognizer's trusted run are in the manual list
    (checks never download a speech model).

Fix round 2 (Codex CXRCPT2, 2026-12-18):

27. **The round's own jobs are the round's** (A): a commit in the AI's call context (`AICallContext`, inherited by the tasks a
    call starts; queued work restores its caller's) counts as the round's own, so generated subtitles or a translation
    landing later never make `undo round=true` refuse. **B139** (not fixed here, backlog): an AI edit, a hand edit, then
    another AI edit inside one round is not caught, as before; the banner's button does the same. It waits for PR 2's
    commit-level origin (each commit records whose it is).
28. **Explicit lineage for cut pieces** (B): `EditClip.cutFrom`, set by the split and never saved; `TimelineLineage` leads a
    piece back to the clip that was there before, so the caption rule and V1's ledger take only that clip's pieces, even when
    its id is gone, and never another playback's.
29. **Effective windows** (C): edges compare the fade and animation windows that render. Not fixed here (for the backlog):
    a split inside an effect window can't keep the original envelope while effects are anchored to a clip's ends (a 10 s
    clip with a 2 s exit split at 9.5 s renders a 0.5 s exit); keeping it needs effects anchored in source time, like
    keyframes. The receipt reports such a split as a change; a freeze's hold has hard edges.
30. **Moves are explained by time, not by being next to an edit** (E): material explains exactly the seconds it added or
    removed, or none; a settings change none.
31. **Pairs by surviving ids, links clip by clip, words settled by identity** (F; `EditLineage`).
32. **Clean means inside a measured pause** (G): the receipt asks the judge with no snapping tolerance (cut_speech and
    listen keep theirs).
33. **Wordless sounds and the file's length** (H): music, effects, ambience and objects are never transcribed or asked for
    words; windows end at the media's end; only a busy slot keeps the baseline for a retry.
34. **History and readings** (I): for `since`, a file touched after the version (its status-change time, which a write, a
    rename into place or a backdated modification time all move) is unproven; the files whose sound is read are frozen too,
    and a waveform reading carries the identity it was read from. Identities aren't stored with versions: the status-change
    time is the evidence (a drive whose file system keeps none, such as exFAT, may let an old-dated replacement through).
35. **Recognition times per range** (J): an older recognition landing late never erases newer words. A window reserves a
    write in its folders before it is read; when Save As moves the project, words still on their way follow once they land.
36. **Also** (D, K, L, M): whole values are compared before any is shortened, and the lines' stacking order is compared;
    the receipt's cancel stops only its own transcription run; the caption rule builds its id tables once per edit (2,000
    clips in under 0.15 s); the import guard reads Swift tokens, not lines.


Fix round 3 (Codex CXRCPT3, 2026-12-18), the last fix round for these problems (the user's cap: three):

37. **The round's own, and only its own** (A): drafts are settled with no AI context, so a subtitle or marker note the person
    was typing is theirs even when an AI save or the autosave an AI edit scheduled settles it; each round has an id, the router
    binds it into the call's context once the round has begun, and a landing counts only for the round it names (a job of an
    earlier round, any session's, makes `undo round=true` refuse). The round's own late subtitles and translations still count.
38. **The retry and cancel checks run on every runner** (CI): `TranscriptionTask.speechIsAvailable` is injected by the checks
    (no recognizer is asked anything; a run cancelled as it starts stops before the recognizer), the cancel's token is
    asserted taken and cancelled, and below macOS 26 the check fails instead of skipping.
39. **Edges read the render copy** (C): fade and animation windows, picture and sound, come from the expanded clips, so a black
    fade between touching shots (two fades there, its transition gone) is a change.
40. **Shifts by covered time** (E): material explains the timeline seconds its coverage gained or lost, overlaps counted once:
    a centred dissolve explains no move, and a dissolve the magnet packed explains its overlap (it used to report a move).
41. **Pairs piece by piece** (F): every run the picture lives on in against every run its sound lives on in, over the media
    both play, placed where it was before the round; new runs only with what they are linked to; a run left with no
    counterpart while the other side plays is unverified. A plain split stays in sync.
42. **Recognition order kept** (J): recognition times are stored with fractional seconds (whole-second files still read);
    Save As's follow runs once after every switch, after the old folder's reservations settle, and merges by recognition
    time (newer wins, the new folder's own newer words stay); it hashes nothing when the old folder holds no words file.
43. **Evidence proves identity or says unverified** (I): a waveform snapshot carries the file's identity only when it is the
    whole reading and the file is unchanged at its end; for `since`, a file the version loader relinked (bookmark, relative
    path, same name) is unproven.
44. **The import guard reads Swift's parser** (M): `swiftc -frontend -dump-parse` lists the imports, `#if` directive lines
    blanked first so every branch is read; an unreadable file or no swiftc is red; awk keeps only the platform rules.
45. **Also** (H, docs, checks): a changed run's missing words stop at the media's end; contract 11 no longer counts a failed
    recognition as retryable; the two check warnings are gone.
46. **Left** (not done in this round, for the backlog):
    - a second Save As reserving the first one's background follow: a reservation on the follow's target can deadlock a Save
      As back and forth (each follow waits for the other's folder); the follow after the second switch still merges what has
      landed by then;
    - status-change time (ctime) in identity equality and memo keys: rename recovery matches a moved file by inode, size and
      modification time, so an in-place same-size rewrite with the modification time restored is still not seen;
    - from the brief, not touched: swapped source windows between surviving ids report the same words lost and added (over);
      B139 (AI edit, hand edit, AI edit in one round: PR 2); B140 (a split inside an effect window); the freeze hold's V1
      same-asset fallback; a stale empty word write still bumps the folder revision.
47. **Fix round 4** (Codex CXRCPT4, 2026-12-18, narrow): recognition times are stored exactly (Date's own seconds since 2001;
    ISO 8601 still read), and Save As's follow keeps the new folder's words on a tie; a pair's surviving pieces meet only
    their clips' own link groups (where known); a directive sharing its line with code or a comment fails the import guard.

PR 2 part A (2026-12-18: who made each change, hands-off ranges, the fixes and their one path; the popover is part B), where
the code's facts differ from or add to sections 8 and 12:

48. **Origin is the call context, not the undo group**: a change is the AI's when an AI call context for that project is
    current as it commits (`EditOrigin`), whether or not it is inside `AIUndoGrouping.step`; the person's undo and redo
    (the undo manager replaying) and a saved state put back outside an AI call (`restoreTimeline`) are kinds of their own, and
    a change that changes nothing is no one's. Only hand edits become hands-off; undo, redo and restores record nothing.
49. **B139's answer refuses more than the sandwich**: any change in the round that is not its own (a hand edit, a state put
    back, a job of another round) stops `undo round=true` (`changed_during_round`) and the banner's Undo This Round, so the
    banner now refuses a hand edit after the AI's last change too (PR 1 let it restore). The person's undo and redo don't count.
50. **Hand edits are recorded for every document, not only during or after a round**: the rolling baseline can start at the
    person's first change, so a later read may list their cuts. A burst is one edit (closed after 1 s of rest with no gesture
    open, or when anything else commits), diffed off the main thread with the hashes this Mac remembers; every save waits for
    the diffs (`saveToFile`), so the file holds every hand edit so far.
51. **What an edit touched** (`EditHandsOff.ranges`) is also the dry run's measure of what a fix touched; a trim counts only the
    seconds it gained or lost, a ripple's second half (a new clip after a split) is counted whole (the safe side).
52. **The fixes use the judge's own suggestion** (`CutVerdict.suggestedInPause`, `suggestedMediaTime`): it keeps a word whose
    midpoint is heard whole and takes out a fragment that is not, so the words heard never change; a suggestion outside a
    measured pause, beyond 0.3 s, on a soft edge or where the words aren't known is held. A click fade goes only on the loud
    side(s) and not on a side whose cut is moved. A resync needs both clips untrimmed this round.
53. **"Cut-sound planning" needs nothing of its own**: fixes never touch a soft edge (a fade, a transition or a cut-sound join),
    so the dry run is edit_clip's own edit plus `TimelineSettlement` (perform's magnet, linkage, reframe and colors, moved
    out of `perform` so both run the same code). A cut on V1 moves with edit_clip's ripple: without it, extending a V1 clip
    into its neighbour is refused as an overlap, magnet or not.
54. **Every read lists fixes, `since` reads too**: only the latest read's can be applied (`EditFixLedger`, revision
    `<project>-r<receipt>`), and the AI's next step names `edit_clips apply_fixes`.
55. **The catalog**: `apply_fixes` and `confirm_token` on edit_clips (`clips` no longer required there), 99,672 of 100,000;
    the card says it may answer needs_confirmation (446 of 450).
56. **The banner's entry point** is `EditFixApply.fromBanner(project)` (on the project's line, in the round's call context so
    the fixes are the round's own; `BannerOutcome`). Part B: it applies the popover's own latest read
    (`EditFixLedger.latest(for:reader: .popover)`), never the AI's; each reader keeps its own entry (item 59).
57. **The E2E can't make a hand edit** (every MCP call is the AI's): "a hand edit after a round stays untouched" is checked on
    real App objects through the real router (`checks/EditReceipt/FixChecks.swift`); the E2E covers the rest of section 13.
58. **"Still equal to the revision" includes the media files**: a file replaced at its path leaves the timeline equal, so the
    files' identities frozen with the read (path, inode, device, size, time) must still hold before anything is applied.

PR 2 part B (2026-12-18: what the person sees), where the code's facts differ from or add to sections 9 and 12:

59. **Two readers, two ledger entries** (`EditFixLedger.Reader`: the AI's reads, the popover's): a popover read never makes the
    AI's revision stale, the AI's next read never replaces the popover's; `apply_fixes` takes only the AI's revision, "Fix these"
    only the popover's.
60. **The popover's read is the AI's read** (`EditReceiptTool.read`, factored out of `changes`), `since` the round's
    `beforeVersion`, on the project's line (`onProjectLine` now binds the line, so the read lets it go once frozen). A round
    without a starting version (a project that was empty when the round began, or never saved) shows no receipt.
61. **When it reads**: on opening the popover (or when the round finishes while it is open), only if no popover read of the
    project as it is now exists; after "Fix these" landed fixes, or said the list was stale. A read running when the popover
    closes is kept for the next open; a change to the project while the popover is closed cancels it. It transcribes missing
    words like the AI's read (the same code), through the shared slot.
62. **The counts** (contract 19): one row of four numbers with their labels (no plural forms to get wrong in any language);
    the summary line now counts the whole film's properties as changes too ("1 change(s): output: canvas." where it said
    "Changes: output: canvas.").
63. **Kinds beside the English** (`SpotReason`, `HeldFix.Reason`, `BannerRefusal`): the English is made from the kind, so the
    AI's JSON is byte for byte what it was; `EditFixes.refusal` returns the kind.
64. **The rows** (changed after the user's notes, item 69): the first 4 spots, problems first, each the change's own time and
    its most important reason; a click lands a second before that time; "and N more" counts the rest, the receipt's uncounted
    overflow included. After "Fix these": "Fixed N." and the held ones with why (up to 4, at their own times), until the
    popover closes.
65. **"Watch only these spots" closes the popover** (it covers the preview) and plays the receipt's spots (at most 12); a click on
    a spot row keeps it open.
66. **The stop before the end is the clock's** (`PlayerClock.stop`, `PlaybackStop`): the tick's end check (`finishAtEnd`) stops
    there too; any `pause()` or placement of the playhead drops it, except the clock landing both again at the sound while it
    plays (placed within 1 ms of the sound's own position: drift too far, an output restart); an edit clears it
    (`documentDidChange`). VideoPreviewView.swift is at its 600 lines with these two lines.
67. **No AI activity**: the popover's read joins the project's line as the person's (`round_receipt`, session `banner`) and
    nothing else: no round call, no job, no keep-awake.
68. **Pictures**: `scripts/render-project-versions.sh` also renders the six receipt states and a contact sheet per language and
    theme (`checks/ProjectVersionsUI/ReceiptRender.swift`); the 23 changes of its banner scene now run in the AI's call context
    (since B139 a change outside it is the person's, and its picture would show the refusal).
69. **The user's notes on the pictures** (2026-12-18, 「都按你的建议改」): the header says the AI's count as edits ("%@ made %d
    edits.", 「%@ 改了 %d 次。」), so it no longer reads like the receipt's places (the app has no form for a count of one, so
    "1 edits" stays as "1 changes" did); every row shows the change's own time (a spot's lead reason's `SpotMark.at`, a held
    fix's `at`) and a click lands a second before it (`EditTolerances.landing`, never before 0); rows come by group (needs a
    look, unverified, plain: `SpotReason.group`, the counts' own split), then time, so the four shown are the problems; the
    App's rank became the shared `SpotReason.priority`, group first; `.replacedSound` carries its status so its group follows
    the counts (needs_look → needs a look, unverified → unverified); zh-Hans: 「剪辑点未能核实」, 「或之前的任务这时才完成」.
    The popover orders the 12 spots the receipt lists (in time); a problem past the 12th is counted in "and N more", not listed.

PR 2 fix round 1a (Codex CXRCPT5, 2026-12-18: what the person keeps; the first fix round for these problems), where the code
now differs from items 48–69:

70. **Every write carries the settled ranges, within its deadline** (findings 3, 8). Save and Save As take their snapshot one
    way (`preparedRequest`): settle the hand edits, again until no burst is open and no diff runs (an edit landing during a
    diff used to stay out), then capture in the same turn. The diffs count against `ProjectFileWriter.deadline`: a media drive
    holding a diff's `stat` ends a save as "not responding", the project stays dirty and the save goes on once the diffs are
    in (a Save As doesn't go on: it never lands late); the writer counts the diffs as busy (`preparing`), so close and Quit
    reach their waiting-for-the-drive decision as for a stalled write. Swept: the blocking saves (checks and dev hooks only)
    and saved versions write the ranges recorded so far: they can't wait, and a version's ranges are never read back into
    protection (going back keeps the project's own). A `handsOff` key without `ranges` reads as damaged (`everything`).
71. **Undo and redo never take protection away** (finding 4). A burst keeps the state after each of its undoable steps (a
    gesture's ticks are one step, its last tick standing for it) and diffs each step, so the ranges are the union of what every
    step touched: 8.5 → 7 → 7.2 s protects 7–8.5 s, and ⌘Z back to 7 s finds the person's edge protected. A range or a touch
    kept by path (its identity not proven: copied or relinked footage may be the same media) meets every asset over its
    seconds, so the doubt holds the fix (Other findings, copied footage).
72. **The person's typing is never the AI's** (finding 5). The drafts and the first responder's resignation (the inspector's
    number fields commit synchronously as they resign) run without an AI call context. A draft or field still being typed when
    a round undo arrives is settled first, as the person's, at both entry points (`undo round=true`, the banner's Undo This
    Round): the round is then refused (B139) and the draft kept, never cleared against the restored text. Swept: going back to
    a version settles it too, so it is kept in the version saved before going back.
73. **A fix keeps every heard word on every sound it moves** (finding 1). The dry run holds every audible sound whose source
    window the settled edit moves (linked partners included) to the proposal's word test: its words known where the edge
    moved (otherwise held: "its words aren't known yet"), no word's midpoint crossed, no word cut at the new edge.
74. **A fix never adds drift or moves another seam** (finding 2; Other findings, deliberate sound shaping). Each fix's dry run
    is compared with the state just before it: new picture–sound drift (a resync's own sound is still checked against the
    state before the round), a gap opened or an overlap made at a seam other than the edge the fix moves (on any track: the
    clips' tail for an out point, their head for an in point), a fade, transition or animation at either edge of a clip it
    moves (a click fade moves none), or a J/L offset (a linked clip's edge apart from its own) on a clip whose cut it moves:
    held, with the existing kinds (`beyondSpan`, `softEdge`, `deliberateOffset`), so the person's words need no new strings.
75. **Left**: nothing of this round's items. Round 1b (another worker): findings 6 and 7, the ledger and slot rows of the
    other findings, the replaced-sound dedup, the twelve-spot cap, time per round. To the backlog: the 0.3003 s reach
    (`EditFixes.swift:191`), every save writing format 42 (the latest-version policy), going back to a version not adding
    that version's ranges, and parts A's and B's known leftovers.

PR 2 fix round 1b (Codex CXRCPT5, 2026-12-18: the popover, watching the spots, time per round; the first fix round for these
problems), where the code now differs from items 56–69:

76. **A receipt is this round's, this document's and this timeline's** (finding 6). A round shows a receipt only when it began
    on the document open now (`AIRound.belongs`: another file opened into the window keeps the short id and the round, whose
    version id would be looked up in the new document's folder); the banner's "Saved before this round" line and get_status's
    `before_round_version` follow the same rule. A popover read lands only for the live round, that document and the timeline
    it froze; anything else is dropped and, with the popover open, read again.
77. **"Fix these" applies the list the popover showed** (Other findings, old and new reads). Its revision is bound at the click:
    a newer popover read replacing it makes the click stale (nothing applied, read again). The ledger never lets a late read of
    an older document replace a newer entry, and the apply path checks right before its commit that its entry is still the
    reader's latest, none of it applied.
78. **Watching spots survives the preview's own rebuild** (finding 7). A rebuild (an optimized-media swap, a relink) places its
    playhead back with `PlayerClock.placeBack`, which keeps a spot's stop armed; before, its seek back during a spot's
    positioned or cold start dropped the stop and the film played on. A Pause, a click or drag and any edit still end the list.
79. **The popover's read never holds the transcription slot while nobody looks** (Other findings, long untranscribed projects).
    Item 61's keep is gone: reads run only while the popover is open, closing it cancels one still running (only its own
    transcription stops; words already written stay), and the next open reads again.
80. **Every spot ranks the rows; alike kinds stay apart** (the spot cap; adjacent voice replacements). The receipt keeps its
    merged spots before the cap (`EditReceipt.allSpots`, outside the JSON): the rows rank all of them, so a problem past the
    twelfth leads, and "and N more" counts every other spot once (item 64's "the receipt's uncounted overflow" only for a
    receipt read back from JSON). A merged spot dedupes its JSON reasons by text, as before, and its kinds by kind, so a
    replaced sound that needs a look beside one not verified leads its row. "Watch only these spots" still plays the twelve
    listed.
81. **Time per round** (section 10, PR 2 item 4): `AIRoundTime` in the router (a call's arrival and end; its turn is the line's)
    and in `AIJobs.finish` (a job carries the round of the call that started it); `round` in get_status's project info; one
    line in the get_status topic. Checked through the router: two calls at once count once, a queued call's wait apart, a job
    landing later, the idle tail, a new round at zero.
82. **Left**: nothing of this round's items; the apply path's last recheck (item 77) has no check of its own (its race needs a
    read to land inside the apply's own awaits). To the backlog, as briefed: the 0.3003 s reach, every save writing format 42,
    going back to a version not adding its ranges, parts A's and B's known leftovers.

PR 2 fix round 2a (Codex CXRCPT6, 2026-12-18: round 1a's gaps; the second fix round for these problems), where the code now
differs from items 70–80:

83. **A save writes only the document it began with** (finding 1). `preparedRequest` takes the document's generation before it
    waits for the diffs; another document opened meanwhile (a Discard, then an Open) makes the save write and adopt nothing: an
    untitled project's Save As used to write the opened file's timeline at the place chosen for the untitled one, and the
    opened file took that place. Swept: both callers (save, Save As), the save that goes on once a late diff is in (its document
    is the one before the wait), the Save As replace question and the save windows (each already checks its document), and the
    writer's queue (each request carries its own timeline).
84. **A diff is part of a save only for a document with a file** (finding 2). An untitled document's diffs are no save's: its
    close and Quit don't wait for them (Quit went round, never suspending, on an empty untitled document in a window that had a
    file until the diff could end). The Quit loop also gives the main actor a turn before each look, so a busy writer's answer
    can land. A named project's diff still holds close and Quit until its save is written.
85. **A round undo never drops a draft typed over a change** (finding 3). A subtitle or marker draft the person changed while
    its text changed in the project (the AI, a translation landing) would be dropped by settling (its compare-and-set). The
    settle before a round undo or going back now leaves it pending, its field unresigned
    (`endPendingTextEditing(keepingTypingOverAChange:)`): when the round's starting point (or the version) puts back the text
    it began on, the undo goes ahead and the draft commits afterwards against it; otherwise
    (`typingOverAChange(goingBackTo:)`) undo round=true and `undo version=` answer `user_typing`, the banner shows one line
    instead of its button (finish typing first), the Versions sheet says it could not go back, and the draft stays as it is.
    Refusing in every case, as first written, only left the draft to the next autosave's compare-and-set (the fresh review of
    this round). The existing rule still drops a draft the person ends, or a save settles, while its text differs from what it
    began on.
86. **The typing is an undo step of its own** (finding 4). Going back and both round undos settle the typing in its own
    `AIUndoGrouping.step` (`settleTypingBeforeRestore`), so the restore no longer joins the automatic group the draft's commit
    opened: ⌘Z after going back returns the typed text, a second ⌘Z the text before it, and no group is left open behind an AI
    call. The step opens only for a draft that commits: an empty group is still an undo step, a ⌘Z that does nothing.
87. **Known words count whatever the sound's role** (finding 5). The dry run checks the known words of every sound a fix moves,
    ambience and music too; the role only decides whether missing words hold the fix.
88. **A fix never moves a sound against its linked picture** (finding 6). The dry run compares each linked picture and
    audio-only sound playing together across the fix by their mapping (how late the sound's media plays against the picture's,
    their speeds), out of step before or not (`EditFixes.displaced`, sounds looked up by link group; in place of the shared
    pair finder, which follows only pairs in step before: a fix could make 100 ms of lead 300 ms). A resync's own sound is
    still checked against the state before the round.
89. **"Watch only these spots" plays every spot the rows rank** (round 1b's "found, not fixed"). `EditReceipt.watchedSpots`:
    every spot in time order (the listed ones for a receipt read back from JSON), shared by the view and the checks; item 80's
    "still plays the twelve listed" no longer holds.
90. **Left**: nothing of this round's items. The fresh review (Opus at xhigh) confirmed one finding, item 85 as first written,
    fixed as above with the pair check made linear; fixing it showed two more, fixed too: the kept draft's field resigning
    (committing it) and the empty undo step (item 86). To the backlog, as before: the 0.3003 s reach, every save writing format
    42, going back to a version not adding its ranges, parts A's and B's known leftovers, and rounds 1a's and 1b's other "found,
    not fixed".

PR 2 fix round 2b (Codex CXRCPT7, and CXRCPT8's findings 2 and 3, 2026-12-18: the second fix round for the receipt's identity,
the first for time per round, the third and last for the typing kept through a restore), where the code now differs from items
76–90:

91. **A receipt never compares with another file's versions** (CXRCPT7 finding 1). A round's starting version is an id of the
    project's folder of versions, and that folder follows the project file's path: Save As started a new folder whose v1 could
    be the round's end, so the popover compared the end with itself ("no changes") and get_status named that version. When a
    write adopts a new file URL (Save As, a save that followed the moved file: `adoptWritten`), the round saves its snapshot
    into the new folder again (`AIRound.projectMoved`), dated when it was first saved (`ProjectVersionStore.save(_:kind:datedAt:)`,
    so a `since` read trusts no media file touched after that moment; the newest version is reused only when no later), and
    names that one; when it can't be saved there is none (no receipt, no `before_round_version`). The popover's read looks
    the id up in the same turn it reads. Swept: the popover's shown round (keyed by round and document, no version id) and a
    read in flight, the ledger (no version ids), get_status, the banner's line and `undo version=`'s suggestion (the round's
    id), the round's end, `before_fixes` and `before_going_back` versions (written into the folder of their moment, held by
    nobody); `get_timeline changes=true since=` resolves its id once, on the line.
92. **A call's time counts for the round that was working when it got its turn** (CXRCPT7 finding 2). The router takes the
    owner once per call, at its turn after the round began (`AICallContext.timingRound`, set by `within`: the round only while
    it is working), charges the call to it at its end only while it is still the project's round, and the jobs a call starts
    carry the same owner (`AIJobs.Job.timingRound`); `AICallContext.round` keeps marking commits (B139). An export or
    `listen mix=true` after a round finished adds nothing to it, nor does a read that got its turn before a round began. Swept:
    the one `noteCall` (now in the router's `run`), `noteJob` (`AIJobs.finish`), a look or a changes read that became a job
    (the job has no owner; the call counts at its end), calls without a project, the banner's "Fix these" (`within`, but no
    job and no router call), `adoptRecovered` (its attempt counted at its finish). Round 1b's "a call outlasting the round's
    idle end" now counts: its turn came while the round worked.
93. **A job tried again counts its attempts** (CXRCPT7 finding 3): `AIJobs.Job.attemptStartedAt`, reset by `reopen`; the job's
    own `elapsed_seconds` still runs from its first start.
94. **Opening the open project again keeps its latest round** (CXRCPT7 finding 4). `rebase` (open_project on a project already
    open) changes nothing for that document, its round finished or still working: its edits, fixes, time, receipt, starting
    version, Undo This Round and round id (timing owners, its jobs' commits) stay; a working round used to restart, and its
    earlier jobs then landed as another round's. Another document starts over as before. get_status shows `round` only once a
    round began on the document (`AIRound.began`): a fresh open shows none.
95. **The typing refusal never says to finish typing** (CXRCPT8 finding 3, words only): ending the field drops a draft typed
    over a change (its compare-and-set). The banner says to copy the text before leaving the field (en, zh-Hans, es); the AI's
    `user_typing` refusal says to tell the user to copy it, wait until they say it is safe, then try again.
96. **A kept draft commits as soon as the restore puts back its text** (CXRCPT8 finding 2). Item 85's draft "commits
    afterwards" waited for its field to end; an undo before that (`undo steps=1`, the toolbar) changed its text again and the
    next autosave dropped the typing. Once the restore's own undo step closed, `commitTypingAfterRestore` commits it as the
    person's own undo step with no AI context, its field left open (further typing starts a new draft). `AIRound.undoRound`
    groups its own restore, so the AI's `undo round=true` no longer wraps the restore and the typing in one step.
97. **The fresh review** (Opus at xhigh, this round's diff) confirmed three, fixed: Undo This Round with the timeline already
    at the round's start left an empty undo step (item 96's grouping; the restore's step now opens only with something to
    restore), a popover read still waiting when another file was opened into the window read the round's id in the new
    document's folder (it now reads nothing), and open_project mid-round restarted the working round (item 94 as first
    written). **Left**: after `undo round=true` committed a kept draft, the AI's next `undo steps=1` takes that typing back
    (it is the last step) and a further AI edit clears its redo (`AIProjectTools.undo`): low likelihood, for the coordinator.
    To the backlog: CXRCPT8 finding 1 (Quit right after a Save As of an untitled, empty project), CXRCPT7's note (a queued
    banner click attaching to a newer round), and the earlier rounds' items as before.

PR 2 fix round 2c (Codex CXRCPT9, 2026-12-18: the third and last fix round for the receipt's identity, the second for time
per round; narrow, then merge without a further review round), where the code now differs from items 91–97:

98. **A failed version write never deletes anything** (CXRCPT9 finding 3, brought in by item 91). The dated write removed
    whatever was at the version's name when it failed, a folder the listing skips included, with its contents. Every version
    is now written and dated under a private name and takes its name with `ExclusivePlacement.create`, which never replaces
    anything: a name already taken is a failed save (that moment has no version), and a failure removes only the private file.
99. **Another document never inherits a working round** (CXRCPT9 finding 1). The main window's project closed and another
    opened there within the idle period kept the round working (item 94's `rebase` kept its phase and `began`): the new
    document's first export counted for it, and its snapshot came before the person's own changes, so a receipt could compare
    the opening state with itself. `rebase` onto another document now cancels the idle end, returns a working round to idle
    and clears `began`; the document's first change begins its round (snapshot, id, timing owner). A round still working on
    another document because the person opened a file into the window (nothing rebases it; the session's next calls are
    refused as "replaced" until it opens that file, another session may take the main window's project over) begins again
    at the next change of the new one (`beginIfNeeded`).
100. **The starting version is named only in the folder it was saved in** (CXRCPT9 finding 2). The folder of versions follows
    the symlink-resolved path at each request, while item 91's carry runs only when the document URL changes: a file moved
    behind a symbolic link keeps its path but gets another folder, where the round's end may be saved as v1. The round keeps
    the folder its starting version was saved in beside the id, and every reader asks `AIRound.startingVersion(of:)`
    (get_status, the AI's result, `undo version=`'s suggestion, the banner's line, `showsReceipt` and the popover's read),
    which names it only while that is still the project's folder: none (no receipt, no `before_round_version`) until a save
    that follows the file carries it.
101. **The fresh review** (Opus at xhigh, this round's diff) confirmed nothing under the bar. **Left**: nothing of this
    round's items. To the backlog, low likelihood: the receipt's readers resolve the project's path on the main thread (the
    popover's read already did, in the same turn), so a stalled drive delays the popover; a folder or link at the next
    version's name makes that project's later versions fail until it is gone (nothing is replaced); an inspect_video mark or
    a film production change that begins a round inside its call marks that round changed by others (the call's context
    names the round before; for an idle round since before this round, now also for a round of another document).

PR 2 fix round 2d (the acceptance on the episode, report section 13; 2026-12-18: new problems after three review rounds, the
high-value small ones fixed, the rest for the backlog), where the code now differs from items 48–101:

102. **A fix is never offered back** (13.5 item 1: in full access a loop). A picture and another file's sound in its link
    group (a voice change, a screen recording's mic) have no offset of their own, so the read after a resync compared with
    the drift its baseline held and offered the slide back. The rolling baseline now carries the offset such a pair is known
    in step at (`PairInStep`): each drift a read finds, each resync applied (a `since` read's too, on the baseline its own
    change takes, unless the rolling reads know the pair already), and a pair still drifted as before, under the clips it
    lives on in now (a stretch cut out of both since). A pair the "before" holds drifted is judged by that offset: put back
    (the fix, or the slide undone) it reads in step and nothing is offered; left as it was it is nothing new; moved further it
    drifts against that offset, and its resync's edges are checked as they were in step. A pair of one file needs none (rule
    13's mapping is its own offset).
103. **A stretch whose language couldn't be told is asked once** (13.5 item 2; 13.3: 4 s on every read after an undo). The
    restored clip's edges need half a second and a second of words around them, too little speech to detect a language. A
    failed detection (`LanguageUndetectedError`; no other failure) is remembered for the run, per content hash and stretch in
    the identity's seconds; a batch of nothing but such stretches is not sent again, and the read says at once they stay
    unverified. Detection listens to the whole batch, so a remembered stretch beside a new one goes again.
104. **Warm reads** (13.3): the cut judge's subtitle evidence finds each cue's clip in one table (a scan of every clip per
    cue took about 12 ms a read on the episode) and isn't built when no cut is judged; a read no longer makes the project's
    canonical form for the fixes' revision (6–7 ms): the apply makes both forms itself, only when the project isn't exactly
    the read's frozen "after". The snapshots' share (about 9 ms) stays.
105. **An effect that stayed is not listed as moved** (13.5 item 4). A shift V1's picture explains is no longer the measure
    for the runs after it on its track; a run moved just as much as the run before it that the picture carried is carried
    along too (where the picture under it changed, its shift isn't known), until a shift is explained on its own track. The
    brief's "a run whose shift is within the tolerance is not a move" was not taken as it stands: a run after a gap that grew
    on its own track (a clip moved by hand into a deleted one's place, the next one left) stays a move (contract 5).
106. **A word once at a seam** (13.5 item 7): the word file's merge keeps one of the same word (letters and digits, any
    case, within 0.05 s) named on both sides of where two recognized stretches meet; a real repeat that close to a seam is
    merged too (accepted).
107. **Time, measured fairly** (the brief's item 6): PR 1's code (`1d37e642`) and this round's, the same scenario in ABBA
    order on the same evening; report section 13.3.
108. **The fresh review** (Opus at xhigh, this round's diff) confirmed five, fixed: the cut after a drift read (item 102's
    carry), a run carried along where the picture under it changed (item 105's second half), a failed detection kept per
    batch, a `since` read's resync never replacing the rolling reads' offset, and tokens with no letters never one word.
    **Left** (backlog): using the take's known language for a short stretch (verified words instead of unverified; it could
    start a model download from a read); the snapshots' 9 ms; and, from report 13.5, the cut fix on narration clips with
    de-click fades (item 3), far-away subtitle lines called unverified (item 5), the read after a click fade repeating the cut
    (item 6), `open_folder` scanning on the main thread (item 8).

PR 2 fix round 2e (Codex CXRCPT10 on round 2d, 2026-12-18: "fix first", five findings; the last round), where the code now
differs from items 102–108:

109. **No resync offered back from a saved version** (finding 1). The version saved before the fixes, or the starting version
    of a round the fix itself began, holds the drift: a read `since` it, or the popover's, offered the slide back. Saved-version
    comparisons take the offsets the rolling baseline knows pairs in step at, the baseline left where it is.
110. **A known offset belongs to its media** (finding 2). `PairInStep` holds the clips, both media identities and the speed
    mapping; a file replaced under the same clip (the clip id kept) has its own offset, so its resync goes back to it, not to
    the old file's. The refs are made where pairs are judged (`EditPairs`), drifted and carried alike.
111. **The direction observed** (finding 3). `offset_before` and the why are what the "before" held (200 ms late, then 100 ms
    late, reads "100 ms earlier"); the offset the pair is in step at travels apart to the resync's proposal and edges.
112. **A failed detection is the request's** (finding 4). Remembered as the very request (stretches by file and window, in
    order): a narrower window or another batch is asked again, since detection listened to one probe of it (a silent intro
    kept 25–45 s of clear speech unrecognized); the repeated undo's identical request still isn't.
113. **Checks that can't pass on a missing answer**: `FixBackChecks`' "nothing offered" checks first require the receipt's
    arrays.
114. **Left** (backlog): finding 5, a word doubled through one aggregate write of several harvested windows (both twins
    arrive together, so the seam rule never compares them; the fix keeps window bounds through the trusted harvest); known
    offsets don't survive a restart (memory per document), so a `since` read after one can still offer a resync back to a
    saved drift; and item 108's list.
115. **The fresh review** (Opus at xhigh, this round's diff) found nothing blocking. Fixed: known offsets were merged by clip
    ids alone, so a replaced file's offset noted by a since read's resync gave way to the old file's (they are now the same
    pair only with the same media and speed mapping). **Left** (backlog, rare): a `since` read takes the rolling baseline's
    offsets even where a saved version holds the pair in step elsewhere (after a restart the baseline starts wherever the
    project opened); a speed change on both clips of a pair whose picture starts past its media's 0 s reads as drift (the
    offset is the anchors', which move with the speed; before this round too).
116. **No target where only another speed is known** (Codex CXRCPT11, round 2f): a pair known in step only at another speed
    mapping of its media has no offset to go back to: the voice sped up, slid, slowed back and all undone left the read
    before holding the slide, which became the resync's target. Such a pair's change now reads unverified with no resync; a
    pair with no known offset at all is judged as before.
117. **The hands-off ranges use no movie** (CI on #619, RCPT2): the motion clean-ups read every `motion-….mov` the ranges name
    as a plain use, so a motion moved or retyped by hand kept its movies everywhere; `ProjectMotionUse` now reads past the key
    ([case](../bugfixes/2026-12-18-hands-off-ranges-kept-motion-movies.md)).
