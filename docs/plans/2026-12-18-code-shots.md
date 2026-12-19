# Code shots: moments that lead the timeline, and rendering part of a shot

> Status (2026-12-18): plan for block 2 (the WhyWithSky branch), revised after Codex's one review (CXSHOTS1, "revise first":
> section 20) and the user's answers of 12-18 (section 2, item 7). It is built after PR 2 of block 1
> ([the edit receipt](2026-12-17-edit-receipt.md)) merges, as one PR with several commits (14). Section 4 lists what was read
> in the code at commit `1426b71d`; elsewhere a `file:line` marks a fact and everything else is proposed. Where the code
> contradicts the brief, the code wins (4).
>
> It covers a code shot's moments (5), what follows them (6), rendering part of a shot (7), the helper's secure origin and the
> WebGPU → WebGL2 → 2D ladder (8), the edit receipt's additions (9) and what the person sees (11). Not covered: 17.

## 1. Why

- Code shots are most of WhyWithSky's pictures: "What If Earth Stopped Spinning" has 33 web-motion clips on V2, "Earth
  Without Humans" (City 3D) 36, ten of them redone there as shots drawn on the CPU.
- **Sound and words are put on picture events by hand.** The improvement list's item 15 asks for effects on the picture's
  events (碰撞、分裂、落地); a re-render that moves an event leaves everything placed on it behind.
- **Half a shot can't be redone.** In City 3D two shots needed only their first part redone; each was rendered as a new page
  and layered on V3 / V4 over the old clip (`Drafts/城市三维版制作记录.md`). A whole render of a City 3D page (28–40 KB of
  HTML) took 26–79 s for 131–355 frames on the M1 (the episode's receipts, `SkyCut/Motion/*.render.json`: 3.4–9.5 frames a
  second, 4–8 s of each outside the drawing pass).
- The test the 12-14 decision report set: 「把玻璃改成琥珀色，撞墙时间和声音都不动」.
- Time per revision is where SkyCut wins (user, 12-18): only the changed frames render, what belongs to a moment follows it
  without another round, the receipt names the few places to watch.

## 2. The user's decisions (2026-12-17 / 12-18)

1. **Content**: 「代码镜头报出自己的关键时刻……音效、字幕、旁白跟着这些时刻走」 and 「只重渲一个镜头里的一段」.
2. **Moments are a contract inside the page**, the same in any engine (Windows will use WebView2). New logic goes into the
   shared Foundation-only module, fed plain values, Apple frameworks behind thin adapters.
3. **Quality first** (「不用限定这么死」): each shot draws the way that looks best and steps down by itself only when this
   computer can't. Ladder: WebGPU → WebGL2 → plain 2D; letters and lines from the browser's 2D engine, WebGPU for light,
   glow, depth of field, motion blur, grain, particles, a 3D camera. macOS 15 is supported. **Users never see the word
   WebGPU.** No Metal renderer. The 12-05 split of who draws words stands ([motion presets](../architecture/motion-presets.md) section 7).
4. 12-18 (「可以按照你说的来」): a secure base URL, and WebGPU drawn on an `OffscreenCanvas` copied into a 2D canvas each frame.
5. **Time** may not get slower per round: measured before and after, never merged slower. **Money**: code shots never cost credits.
6. Process: one PR, several commits; Opus 5.5 max writes, Codex reviews; one review of this plan; at most three fix rounds per
   problem; UI pictures first; a release after the merge, manual regression lists first.
7. 12-18, on this plan's questions (「按你的建议，先只给 AI 用，没有 macOS 15的 Mac」): **ties and part renders are the AI's only**
   in this block (the person's hand-made ties and inspector part renders stay in 17); **there is no Mac on macOS 15**, so that
   path is untested on a real Mac: it is simulated, and on a real one the capability probe decides by itself (8.4).

## 3. In short

- **Moments** (5): the page names them in `window.motion.moments`; the clock reads them; SkyCut snaps and maps them.
- **Following** (6): an AI call names the shot and moment an item follows (`add_clips … follow`, `set_motion … ties`); linkage
  rule 14 moves it with its moment, in the same undo step.
- **Part renders** (7): `range=[from, to]` draws only those frames, checks the seams, copies the rest byte for byte, or refuses.
- **Helper** (8): WebGPU only where a locked secure load is proven, and only offscreen; a ladder SkyCut chooses; a step-down
  that says so.
- **Receipt and UI** (9, 11): moments, redrawn frames, shots drawn again; ticks, a tie mark, three inspector lines.

## 4. Facts from the code, and where they change the brief

1. Pages load with `loadHTMLString(html, baseURL: nil)` (`PageWorker.swift:68`); only the first main-frame load of `about:blank`
   passes (`Lockdown.swift:152-158`); one content rule blocks every URL, with no resource type (`Lockdown.swift:46-52`). The
   probe's https page ran in a view with neither the rules nor the lock (`impl-briefs/reports/webgpu-probe-2026-12-18`).
2. **HEVC motions are all-intra** (`MovieSettings.swift:35-37`; every sample a full sync sample, `MovieReadBack.swift:59`): a join
   may fall on any frame, so **the brief's GOP re-encode is never needed**. But each encode has its own format description,
   and SkyCut accepts one per movie (the first video track's, `MovieReadBack.swift:14-31`); the read-back reads sample tables
   only, no bytes (`:7-9`).
3. In an encode with alpha, frame 0 gets a corner pixel lowered to at most 254 (`FrameEncoder.swift:72`, `WebMotionPixels.swift:78-80`).
4. Receipts keep a SHA-256 of each frame **as drawn** (`WebMotionResult.swift:115-116`): proof of what reached the encoder, not of
   the movie's bytes. The receipt is written in `verify`, before the movie's rename, and names no movie bytes
   (`WebMotionCache.swift:92-99`); a hit counts six passed entries, not six distinct names (`:111-117`). The official previews
   decode receipts and pin the set of six (`checks/MotionPlacement/OfficialPreviews.swift:12-23`). Save As carries the movie or
   its clean mark, not the receipt (`WebMotionProjectFiles.swift:97-121`), inside the project write (`VideoEditProjectFile.swift:197`),
   which has 15 s (`ProjectFileWriter.swift:69`).
5. The key: page, sorted parameters, duration, size, fps, renderer / macOS / build / WebKit, fonts, a forced format
   (`WebMotionCache.swift:15-37`); the movie is `motion-<key>.mov` (`:62`), named before rendering; installing renames over that
   name (`WebMotionCacheFiles.swift:57-63`).
6. No moments today. `hit` is an input mapped raw as `start + (hit − sourceStart) / speed` (`AIMotionReport.swift:32`,
   `WebMotionActions.swift:106-118`); the clock reads only `duration` from `window.motion` (`PageClock.swift:261-281`).
   Top-level `duration` and `hit` win over `parameters`, which win over the stored record (`AIMotionRequest.swift:56-57`); a
   template brings its own record (`:26-44`). A call that leaves the shot equal is answered `unchanged` and noted nowhere
   (`AIMotionTool.swift:57-65`).
7. Frame `i` is drawn by page instance `i mod k` (`FramePasses.swift:195`); eight samples are drawn again (`:264-281`).
8. Linkage follows V1's picture (and, by rule 11, a subtitle's sound off V1); nothing follows a V2 code shot. `TimelineLinkage.follow`
   (`VideoEditTimelineLinkage.swift:197-212`) runs only with the Linkage switch on: from `TimelineSettlement.settle`
   (`TimelineSettlement.swift:23-24`) and `liveApply` (`VideoEditProject.swift:473`); `endLiveEdit` only registers undo.
   `followMain` moves or deletes every untouched item by rule 13 or the ledger first (`:218-240`) and settles collisions once
   (`:268-274`); a V1 drag carries what sits on the dragged pictures live (`attachments`, `:373-392`).
9. Rule 11 covers original cues whose provenance names a clip off V1 **and that sit on it**, and translations sitting on that clip
   whose originals all come from it (`VideoEditTimelineCaptionSource.swift:49-66`); a cue away from it, such as the right half's
   after a split, follows the picture (`:17-20, 47-48`). `cueMeta` lives in SrtFlowCore, keyed by original cue ids only
   (`SubtitleCompanion.swift:99-100, 152`); the receipt compares it as one entry (`EditSnapshotFields.swift:146`).
10. Two AI paths commit through `restoreTimeline` without settling: sync_voiceover (`AIBatchEditTools.swift:80-86`; its plan has
    linkage off, `AIVoiceoverSyncPlan.swift:141`; it reports `linkage_reapplied: false`, `AIVoiceoverSyncTool.swift:121-135`) and
    the receipt's fixes, which adopt the dry run's settled state (`EditFixApply.swift:139`; "Fix these" runs in the round's AI
    context). Undo This Round restores verbatim (`AIRound.swift:212-223`).
11. Save As changes `documentURL` without a new document generation (`VideoEditProjectSaving.swift:323-345`); a motion render takes
    its folder when it starts (`WebMotionActions.swift:34`). Clean Up deletes a cleaned project's own movies, which its open clips
    use, and refuses while an AI job runs on it, checking at its survey and before its loop (`WebMotionCleanup.swift:5-10,
    178-182, 222-231`); set_motion is such a job (`AIMotionTool.swift:40`).
12. An effect's hit places it (`AIClipHit.swift:30-33`, from `AITimelineTools.swift:263`) and is forgotten: no clip stores its hit.
13. The receipt's asset for a code shot is its record minus provenance (`EditAssetKeys.swift:40-44`, `EditSnapshotFields.swift:93`),
    so a movie drawn with another method or on another system reads as unchanged; runs match on exact keys, source range included
    ([edit receipt](../architecture/edit-receipt.md) contract 5).
14. `SrtFlowShared` is Foundation-only with no dependencies (`Package.swift:39-42`), so `FrameGrid` (SrtFlowCore, `FrameGrid.swift:37`)
    stays out: adapters hand it frame numbers, as `EditTolerances` does. The helper depends on `SrtFlowWebMotionKit` only (`:52-55`).
15. Project format 42 (`VideoEditProjectFile.swift:40`); every save writes the latest.
16. **Three UI languages, not five**: en, zh-Hans, es (`AppLanguage.swift:9-13`). The person's error text for a render is the
    renderer's own, verbatim (`WebMotionEditorModel.swift:123-128`).
17. The catalog is at 99,672 of 100,000 ([AI interface](../architecture/ai-control-mcp.md) item 71); a tool's schema may take 4,500
    bytes, with two named exceptions whose list may not grow (`checks/MCP/CatalogTextChecks.swift:50`); the batch tools list only
    the id and take their single tool's fields (`MCPBatchTools.swift:43-46`); the router checks only that listed times are finite
    numbers within a day (`MCPTimeArguments.swift:101-122`).
18. `AIJobs.start` holds the Mac awake and `finish` counts the job into the round's time (`AIJobs.swift:96-130`).
19. CI runs on `macos-26` only (`.github/workflows/checks.yml:49`), and there is no Mac on macOS 15 (2, item 7).
    `VideoEditModels.swift` is 598 of 600 lines; `VideoEditProject.swift` and two check mains are baseline files that may only
    shrink; `checks/timeline-drag-wiring/linkage.sh` greps perform's `settle` call and settle's `follow` call word for word.

## 5. Moments

### 5.1 The page contract

- `window.motion.moments`: an object `{name: seconds}`, or a function returning one, computed only from `MOTION_PARAMS` and
  `MOTION_RENDER`'s size, fps and duration (never its `method`: 8.3), so a step-down can't move them.
- Names `^[a-z][a-z0-9_]{0,31}$`, at most 24; seconds finite, `0 ≤ t ≤ (frames − 1) / fps` (`WebMotionRequest.swift:104-107`).
- `hit` is SkyCut's: the record's hit counts as a moment named `hit` when above 0, raw, as placement uses it (Fact 6). A page
  moment named `hit` is refused.
- `frame(t)` uses the same numbers and draws any frame without having drawn the ones before (frames come out of order).

### 5.2 How SkyCut reads them

- The clock's `finishLoading` reads them after fonts and `motion.ready`, at render time 0, in every page instance (a JSON round
  trip). The helper snaps each to the first frame its render draws at or after it, on the render's own grid (a
  `firstFrame(atOrAfter:)` beside `WebMotionRequest.time(ofFrame:)`, rounding as `FrameGrid` does).
- All instances must agree, else `same_twice` fails with both values. A step-down attempt whose moments differ from the attempt
  before (when that one loaded) is refused. No new check name: the six are the page contract the guide lists, and the previews
  pin the set (Fact 4).
- A malformed declaration fails `frame_entry` in a render the AI asked for in that call; recovery and Render Again treat it as
  no moments, with a warning (a page from before block 2 may use the name for its own data).
- Warning, not failure: a moment whose frame hashes the same as the one before ("the picture doesn't change at 'land'").
- The result and the receipt carry `moments` (name, frame, time); a cache hit returns them.

### 5.3 Stored and timed

- `WebMotionClipProvenance.moments`: render facts, out of the asset identity, `sameEdit` and versions. A movie rendered before
  block 2 has none ("unknown", never "empty") until it is rendered again; its key doesn't change (8.1).
- `MotionMomentTimes` (shared module, fed a piece's values and the project's half frame by the App): a piece shows moment `m` when
  `sourceStart ≤ m < sourceStart + sourceDuration` (± 0.0005, half-open); its time is `timelineStart + (m − sourceStart) / speed`,
  computed the same way when `m` lies outside the piece (trimmed out). That covers trims, speed, splits and a freeze (the hold is
  a still; the piece after it keeps the record, shifted). Transitions are V1's and never move a clip's frames
  ([transition handles](../architecture/transition-handles.md)).

### 5.4 What the AI sees

- `get_timeline`: each `web_motion` gains `moments: [{name, at, local}]` (`at` while shown); tied items carry
  `follows: "<shot>.<moment>"` and `off_by` when off it. set_motion's result: `moments`, `moment_warnings`; `look_times` = 10 %,
  up to three shown moments, 90 %.
- Guide: topic set_motion gains `moments`, `ties`, `part_render` and `methods`, named in its reading tip and answered in parts
  ([MCP guide](../architecture/mcp-guide.md) contract 6); add_clips' topic explains `follow`; new result names in `CatalogNames.swift`.

## 6. Following moments

### 6.1 What can be tied

| Item | Tied? |
| --- | --- |
| A clip off V1 in no link group: an effect, music, narration, a picture on V2+ | yes |
| A text, shape or filter | yes |
| A standalone original subtitle cue (typed or imported: no provenance) | yes; its translations move with it |
| A cue whose provenance names a clip (narration off V1: rule 11; V1's own sound: rule 12 keeps it on its words) | no (6.5) |
| A translation cue | no: it goes with its original |
| A V1 clip or cut | no: moving V1 re-times the film; the receipt reports a cut that was on a moment (9) |
| A clip in a link group (a picture with its own sound, that sound, detached audio) | no: rule 13 keeps the pair together |
| A code shot; a motion-preset group member | no: shots lead; preset groups come later (17) |

### 6.2 How a tie is made: explicitly, by the AI

- **`add_clips … follow: "<shot id>.<moment>"`** (one string per item): lands the clip's hit (a sound effect's peak, or `hit`)
  on the moment, else its start; not with `start` or `hit_at`; the moment must be shown. Its time is read inside the commit's
  `perform`, after `AIClipHit.land`'s awaits, so a shot moved meanwhile still gets it right. Anchor: that source second; offset 0.
- **`set_motion clip_id=<shot> ties: ["<item id>:<moment>"]`**, alone (refused beside `page`, `template`, `parameters`, `range`
  and the other render fields): ties existing items where they are, narration from add_voiceover and sync_voiceover included;
  `"<item id>:"` unties. Anchor: the item's own second at the moment's time when it lies inside the item, else its start;
  offset: the anchor's time minus the moment's. It is a plain edit, not a render: one `perform` in `AIUndoGrouping.step`,
  `changed` from the state, the round noted as for any edit (not AIMotionTool's render path, which would call it unchanged, Fact 6).
- Refused, nothing changed: an unknown shot, a moment not shown, an item 6.1 excludes, an item tied to another shot (untie first).
  The person, the receipt's fixes and sync_voiceover tie nothing (2, item 7).
- Only add_clips gets `follow` (the calls that place sounds, the main case); texts, shapes, filters, cues and narration already
  placed take `ties`, because a field on every placing tool doesn't fit the catalog.
- **Catalog**: `range` about 184 units (Codex's reconstruction); `follow` about 100 and `ties` about 140 (estimates); 328 free.
  Room comes from moving set_motion's card and its `restore`, `format`, `fonts`, `fields` and `page` wording into its guide
  sections (about 300 units), then add_clips' if needed. Both encodings (the catalog and set_motion's schema bytes, now about
  2.4 KB) are measured after PR 2 merges; no limit rises.

### 6.3 Stored

- `MomentTie {shot, moment, anchor, offset}` lives in SrtFlowCore (where `CueMeta` is), decoded leniently (`try?`), on
  `EditClip`, `TextOverlay`, `ShapeAnnotation`, `FilterClip` and an original cue's `CueMeta` (a companion is made for typed cues
  when needed); written only when present; **format 43** (`requiresFormatVersion43`): an older writer would drop it.
- `EditSnapshotFields`: the four tables, and a new field table for `CueMeta` (today one entry, Fact 9, where a new field would
  pass the guard unseen).
- Copies (paste, `duplicate_items`) drop it. A split gives it to the piece that owns the anchor, half-open (a split exactly at the
  anchor gives it to the right piece); `TimelineClipSplit.make` builds that piece field by field (`TimelineClipSplit.swift:13-73`),
  so it carries the tie explicitly. `VideoEditModels.swift` needs a small extraction first (Fact 19).

### 6.4 The order in every change

In `TimelineSettlement.settle` and a new `settleLive` (liveApply's settling moves there, so `VideoEditProject.swift` doesn't grow):

1. **Magnet**, as today.
2. **Bookkeeping, always** (whatever the switch, outside `follow`):
   - upkeep of the change's own edits: a tie is dropped when the change moves its anchor's timeline time (a deliberate remap),
     the anchor leaves the item's source, the item's media is swapped (`edit_clip file`, an upscale), it joins a link group, or
     its shot or moment is gone; any other change (volume, a tail trim, fades, look) keeps it, even while the item is off its moment;
   - re-pointing at splits: a tie whose moment now lies in a split shot's right piece names that piece, and original cues whose
     source lies in a split narration's right piece name that piece (`cutFrom` lives only in this change, so this is the moment).
3. **Linkage, only with the switch on** (`TimelineLinkage.follow`, rule 7's one place):
   - ownership: every item with a tie is its moment's; the cues rule 11 gives a tied narration (6.5) are the narration's; V1's
     rules skip them all, and a V1 drag doesn't carry them;
   - V1's rules as today; shots on V1's pictures move with them;
   - **rule 14**: each owned item moves by its moment's shift (the moment's time after minus before), keeping its offset;
   - one collision pass for every move (`TimelineLinkageLanding`). A move that would put an item before 0:00, or a voice clip
     (a saved or inferred voice role, heard: not muted, hidden or silenced by its lane) over other heard voice on any track once
     every move is made, isn't made: the item stays and is reported; nothing is trimmed;
   - rule 11 for the narration-owned cues of moved narration; a tied original's translations move with it.
4. **Reframe and colours**, as today.

- Rule 10 is amended: with the switch off nothing follows, but step 2 still runs. Turning the switch back on moves nothing; an
  item left off its moment stays off (reported) until it is tied again.
- Same undo step as the change. Undo, redo and restores put states back verbatim. Results that report linkage add `followed` and
  `not_followed: [{id, why}]`, read from the final placement. Cost: an early return without ties; linear in ties.

### 6.5 Subtitles

- **Follow their narration**: an original cue whose provenance names a clip off V1 and that sits on it, and a translation sitting
  on that clip whose originals all come from it (Fact 9). A tied narration takes them along (step 3). A split re-points the right
  piece's originals (step 2), so the lines keep their owner through later edits; the linkage doc's known limit goes.
- **Follow V1's speech**: a cue made from V1's own sound keeps following its words (rule 12) and can't be tied.
- **Standalone** (typed or imported, no provenance): follows V1's picture as today, unless `ties` ties it; then it and its
  translations move whole with the moment (rule 12's two-end retiming is V1's).

### 6.6 Paths that commit without settling (Fact 10)

- **sync_voiceover** runs steps 2–3 on its plan before its final validation, commits, and returns the real report (`followed`,
  `not_followed`; its own mapping still isn't re-linked).
- **The receipt's fixes** adopt a dry run that already settled; `EditFixRules` sees every move it caused (a slid run counts as
  touched whole) and holds a fix that would move what the person changed by hand (contracts 15–16).
- **Recovery** never moves an item. If a movie recovered on another system has other moments, they are stored and the tied items
  are reported off their moment (9).

### 6.7 Why following is part of the change, not one of the receipt's fixes

- 跟着这些时刻走 is linkage's 跟着画面走, which moves things in the same step. Through a fix, a moved moment would leave the film out
  of step until the AI read the receipt and applied it: another call each round and two undo steps for one intent; the person's
  own changes (dragging a shot, the inspector's Re-render) have no round at all.
- Hands-off ranges and the permission rule govern automatic fixes of the AI's mistakes (edit receipt contracts 15–17); an explicit
  tie is the AI's stated intent, and a hand remap of the item unties it. So no new fix kind; the receipt reports what couldn't follow.

## 7. Rendering part of a shot

### 7.1 The request, checked before anything is queued

- `set_motion clip_id=<shot> range=[from, to]` with `page`, `template`, `parameters` or `fonts`; page seconds, like `hit`.
- `AIMotionRequest` refuses, with nothing queued: a `range` that isn't two finite numbers with `0 ≤ from < to ≤ duration`, or
  covers no frame, or every frame (that is a whole render); `at`, `hit_at`, `hit`, `duration`, `format`, `track` or `ties` beside
  it; a merged record (after `parameters` and `template`) whose duration, hit, size, fps or forced format differ from the clip's
  (Fact 6); a recipe past its caps (8 parts, 3 earlier sources, 1 MB of earlier pages). `range[]` also joins the router's time
  check (Fact 17).

### 7.2 When SkyCut can join

Otherwise the call is refused with one reason code, and `next_step` says to render the whole shot:
- the shot's movie is there with a bound receipt (7.6); a movie whose receipt was written before block 2 gets one whole render first;
- its key equals what its record renders on this Mac today with its **recorded** method (versions, fonts, and for a ladder page
  that method and the adapter, 8.3); a range is drawn with that method, and a capability failure refuses it;
- the range fits the kept movie: no see-through frame into an opaque (HEVC, or ProRes without alpha) movie;
- the project's clean-up isn't under way (Fact 11).

### 7.3 What the helper does

1. Loads the new source's page instances; draws the range and up to two seam frames on each side inside the shot.
2. Each seam frame must hash as the kept frame's receipt says, else the range is refused (`seams_differ`, naming the frame and
   its time; not `same_twice`, which means the page keeps state).
3. Eight samples inside the range are drawn again; the blank rule runs over the whole movie (kept flags from the old receipt);
   moments as in 7.8.
4. Encodes the range as one segment in the kept movie's format and alpha mode.
5. Joins by passthrough: the kept samples and the segment's, each retimed to its frame's time. Accepted only when the segment's
   format description equals the kept movie's (codec, size, colour and alpha extensions), every kept sample's bytes equal the
   base's, the frames on both sides of each seam decode exactly as in their source movie and segment, and `MovieReadBack` passes.
6. Anything else is refused: no other encode is tried, and the answer says why.

### 7.4 What may be claimed

- "Kept byte for byte" for the kept frames (compared after the join); "seams checked at N frames" (two drawn and decoded each side).
- Drawn-pixel hashes prove only what was drawn: "drawn the same", never "the same movie".
- Never "the new page draws the kept frames the same", nor that a page is random-access: sampled replays and seams are partial
  evidence.

### 7.5 The recipe the clip keeps

- `WebMotionClipRecord.parts` (frame ranges in order, each naming its source, and the digest of the movie its kept samples came
  from) and `earlier` (the pages, parameters and fonts kept for the frames they still draw). The record's own page, parameters
  and fonts are the newest, what the AI and the inspector edit. `nil` = drawn whole, as today.
- One method and one render identity for the whole movie (7.2 makes a range match them), stored once. The segment boundaries
  (each encode's first frame, with its alpha mark) are kept even where neighbouring parts share a source.
- A render without `range` draws every frame with the newest source and drops `parts` and `earlier` (the guide and the inspector
  say so). `project:<clip>` reuse gives the newest page, drawn whole.
- The key: a whole record's identity gains nothing; with parts, it adds each part's frames, its source's digest, the base's
  digest and the segment boundaries, so a composite made from another base never shares a name.
- Format 43: an older writer would drop the recipe, and recovery would draw every frame with the newest page.

### 7.6 A movie and its receipt, published as a pair

- A new receipt binds its movie: the whole file's SHA-256, hashed in the helper's read-back (one sequential read, roughly 0.05 s
  for 10 s of 1080p HEVC and 0.2 s for ProRes 4444; counted in T1), and the file's identity (inode, size, modification time)
  after the rename. New fields decode as optionals, so old receipts and the previews still read.
- Published crash-safely: movie and receipt are staged side by side; the movie is renamed into place, then the receipt. A crash
  in between leaves no hit, and the next request renders again.
- A cache hit needs six distinct passed checks and the movie's identity to match (a stat). On a mismatch (a copy: Save As, a
  copied folder) the file is hashed once; when it matches, the receipt is published again with the new identity.
- Receipts from before block 2 keep today's rule for hits (nothing renders again because of this block) and can't be a range's base.
- Save As carries each receipt with its movie and checks sizes only: hashing waits for the first use, outside the write's 15 s.
- A movie is published again under its key only when it is missing or its receipt fails (and in the checks' forced renders), never
  over a movie with a valid receipt that clips use.
- At the commit the project's motion folder is checked again: after a Save As during the render (a new folder, the same
  generation, Fact 11), the movie and receipt are carried there first, with Save As's rule, or nothing is committed.

### 7.7 Recovery, Render Again, clean-up, undo, crashes

- Recovery and Render Again draw every segment from its source with the **recorded** method and join them the same way; upgrades
  to the intended method come only through an explicit render. On the same identity each part's frames digest must match
  ("drawn the same"); on another system it renders afresh with the existing warning.
- A composite that can't be joined again is left missing, with the reason: export refuses it as any missing motion
  (`WebMotionReadiness`), Render Again says why, and a whole render (set_motion without `range`, the inspector's Re-render) drops
  the recipe and says so in plain words.
- Clean Up deletes a cleaned project's own movies by design (Fact 11). A range render guards itself: the helper checks the base's
  identity before copying, the commit checks it again, and no range starts while the project's clean-up is under way (7.2).
- One undo step (`WebMotionActions`' commit); the previous movie stays (the composite has its own key); redo brings the composite
  back; an unused one goes at close, as today. A crash installs and commits nothing.
- Captured before rendering, compared after it and at the commit: the document generation, the clip (`sameEdit`, now covering the
  recipe), its source lane, the base movie's key and identity, the project's folder.

### 7.8 Moments in a part render

- A composite's moments are each part's source moments inside that part; a render giving one name twice (kept frames and range)
  is refused; moments outside the range stay as they were.

## 8. The helper and the ladder

### 8.1 The secure origin, only where it is proven

- Used only for an attempt with the method `webgpu`. Every other render keeps today's locked `about:blank` load, so its pixels and
  key stay as they are: **no renderer version bump**.
- A calibration run proves, under the production lock, before the first `webgpu` attempt on a macOS build, WebKit and Mac: the
  document loads at `https://motion.skycut.invalid/` (with `loadHTMLString`, else `loadSimulatedRequest(_:responseHTML:)`) under
  the unchanged rules; the navigation delegate sees exactly that URL once; `isSecureContext` is true; and every capability a
  secure context adds (storage, OPFS, the Cache API, BroadcastChannel, Web Locks, service workers, notifications, credentials,
  Payment Request, clipboard, share) is switched off and read back, or proven absent or refused.
- Anything unproven: `webgpu` is unavailable there, reported with why (8.4), and the ladder takes WebGL2 or 2D. A lock exemption
  is the user's call alone.
- `.invalid` is a reserved name, not an egress guarantee; the locks are the guarantee.

### 8.2 WebGPU in the page clock

- The pattern (guide section `methods`): draw on an `OffscreenCanvas('webgpu')`, await the GPU work, `transferToImageBitmap()`,
  `drawImage` into a 2D canvas, `bitmap.close()`; `frame(t)`'s promise resolves only after that copy, and the clock also awaits
  every queue the page submitted to.
- One frame in flight per page instance; the GPU process is in the memory watch.
- A `webgpu` context on a canvas element is a page error naming the pattern (it would be captured a frame late).
- A lost device, an out-of-memory error, a lost WebGL context, or no adapter for the chosen method is a **capability failure**,
  not a page error. The wrappers pass everything else through, so untagged pages draw as before.

### 8.3 The ladder and the step-down

- A page names its methods, best first: `<meta name="skycut-methods" content="webgpu webgl2 2d">`. Without the tag nothing changes.
- The App picks the method for each attempt from the capability (8.4) and sends one; the page reads `MOTION_RENDER.method`.
- **The key includes the method and, for `webgpu` and `webgl2`, the adapter's identity** (vendor, architecture, device,
  description, a digest of its features and limits), from the capability cache, so it is known before the render; with no
  cached answer the set_motion job first runs the calibration on its own (and nothing is a cache hit). A stepped-down movie never
  shares a file with the intended one.
- A capability failure: after the helper and its WebKit processes are gone, `WebMotionCache` tries the next method in a new run.
  Recorded in `provenance.method` (`{used, wanted, why}`); recovery keeps the recorded one (7.7); an explicit render tries the
  intended method again. Never claimed as the intended look: results, `get_timeline`, the inspector ("rendered with a simpler
  method", in plain words, in the past tense: a carried movie keeps its method on another Mac) and the receipt (9) say so.

### 8.4 What the AI and the person are told

- The capability is measured only in a calibration run: the 8.1 proof, a device created, an offscreen draw copied into 2D and
  snapshotted, all under the production lock; cached per macOS build, WebKit and Mac. `get_status`'s `motion_rendering` only
  reads that cache ("unknown" until measured): no probe, no job (Fact 18). The guide tells the AI to write a fallback method into
  every GPU page.
- **macOS 15**: WebGPU may be absent in its WebView. There is no Mac on macOS 15 (2, item 7) and CI runs macOS 26 only, so that
  path is untested on a real Mac: the checks simulate it by switching WebKit's WebGPU feature off, and on a real one the
  calibration decides by itself.
- The person's inspector and recovery notices show SkyCut's own capability and clock messages as kinds in their language, never
  an API name; a page's own error text stays verbatim (Fact 16), and the guide tells the AI never to name rendering APIs in it.
  `scripts/check-localization-coverage.sh` fails on WebGPU or WebGL in any string table.

### 8.5 Determinism and limits

- The guide's rules for GPU pages: build devices and pipelines in `ready`; no float sums ordered by atomics, no timestamp queries,
  no uninitialized buffers; randomness only from `MOTION_PARAMS`, `t` and the seeded `Math.random`.
- The six checks stay partial evidence. For GPU pages the checks also draw every frame twice, in order and shuffled, and compare
  them all, with alpha; this Mac's macOS 26 hardware is in the manual list, macOS 15 is not testable (8.4).
- Snapshots stay 8-bit BGRA; limits unchanged (4 s of script a frame, 60 s + 4 s a frame in all).

## 9. The edit receipt

Block 1's receipt, spots, rows and kinds are reused; nothing is a second mechanism.

- **Snapshot**: per shot its moments (name, timeline time, shown), per item its tie and offset; a code shot's piece carries its
  movie's key and, for a composite, the base it kept samples from and the spans it redrew.
- **A shot drawn again**: a source that didn't change under a movie key that did (another method, system or recovery) is a change
  ("drawn again"; a step-down needs a look), never "unchanged" (Fact 13).
- **`moments`** (new section): per shot, moments moved (from, to), gone, new or not shown; `off_moment`: tied items more than half
  a frame off their moment plus offset, with why (switch off, before 0:00, voice over voice, a recovery on another system);
  `near_moment`: untied items and V1 cuts that sat on a moment before the round and are off it now (report only).
- **Part renders**: when the composite's recipe names the movie the clip had before as its base, the change is only the redrawn
  spans, and the kept spans count as unchanged; otherwise the whole shot changed. This amends contracts 3 and 5.
- **Explained moves**: a tied item's shift equal to its moment's is explained ("moved with its moment"), like contract 5's V1 case.
- **Kinds** (`SpotReason`): `.moment`, `.drawnAgain` plain; `.offMoment`, `.nearMoment`, `.steppedDown` need a look; rows, counts
  and the person's words as in contracts 19–20.

## 10. Where the logic lives

- **`SrtFlowShared`** (Foundation-only, fed frame numbers and half frames by its adapters): `MotionMoments` (names, bounds,
  agreement, the composite and part-render rules), `MotionMomentTimes`, `MotionRecipe` (overlaying a range, caps, seams, segments),
  `MotionMethods` (the meta tag, the choice), `MomentTies` (upkeep, re-pointing, ownership, the follow plan), `EditMoments`.
- **SrtFlowCore**: the stored `MomentTie` (6.3).
- The helper gains a dependency on `SrtFlowShared`, so it validates with the App's own rules.
- **Adapters**: the helper (the clock's JavaScript, snapping on its grid, the AVFoundation join, hashing and decode checks); the
  App (`TimelineMomentFollow` in `TimelineSettlement` and `TimelineLinkage.follow`, `WebMotionCache`, `EditSnapshotAdapter`).

## 11. What the person sees

- **Timeline**: ticks for a shot's moments on its block, drawn in the block's own drawing (no view draws a moment, each has only a
  small hover target inside the block; the block reads only its clip: [preview perf ratchet](../architecture/preview-perf-ratchet.md)),
  named on hover; a small mark on a tied item ("Tied to moment ‘shatter’": true with Linkage off too, 2026-12-18 review of the
  pictures); a faint mark where a composite's parts meet.
- **Inspector** (`WebMotionInspectorSection`): the moments (read-only); "Part of this shot keeps an earlier version (0–4.96 s).
  Re-render draws the whole shot again."; "Rendered with a simpler method: there wasn't enough graphics memory." (Codex CXSHOTS2:
  never "on this Mac", only a cause the render recorded.)
- **The AI banner's receipt**: the new kinds' rows. No new button, panel or setting; ties and part renders are the AI's (2, item 7);
  following obeys the Linkage switch.
- **Pictures first**: `scripts/render-code-shots.sh <folder>` (new, not in check-all; `checks/CodeShotsUI/` on `Snapshot.take`)
  draws all of it in en / zh-Hans / es, forest and classic, from sample values, before any logic; shown to the user.
- Localization in three tables (Fact 16); zh-Hans with Apple's names; `checks/preview-perf-wiring.sh --fix`; instant help.

## 12. Time

### 12.1 Step 0, before building

- **The copy**: APFS clones in a scratch folder outside `~/Downloads` (a scratch app reading under it makes macOS ask the person
  on screen for folder access), with City 3D's project, its `SkyCut/Motion` sidecars (2.4 MB) and the 72 media it
  names (25.8 MB); and "What If Earth Stopped Spinning for One Second.skycut" with its `SkyCut/Motion` sidecars (2.8 MB, 66 clean
  marks, so opening it renders nothing) and its 64 media (81 MB); in their relative layout. Only the shots under test are rendered
  (about 75 MB per 10 s of HEVC). Under 1 GB; deleted after the report.
- Both builds run hidden as scratch apps, driven by a scripted MCP client (no AI quota), as in block 1.
- **T1, part vs whole**: City 29's 3D page (34,727 bytes) on a 10 s V2 clip, 240 frames at 1920 × 1080. A change that draws only
  from 5 s on (the client wraps `frame(t)` to lay a translucent amber over the sky from 5 s, a new shade each run so nothing is a
  cache hit): before, a whole render; after, the same and `range=[5, 10]`.
- **T2, a round through job completion and save**: on the One Second copy, ten calls (three effects, two texts, a set_motion cache
  hit, `get_timeline`, `changes=true`, `save_project`; after block 2 with `follow` and `ties`), cold (first after launch) and warm.
- **T3, landing**: one commit that moves a shot with 30 tied items (a V1 ripple, a drag), timed around `perform`.
- **T4, drawing**: the preview-perf bench (`SRTFLOW_BENCH_OUT`) scrolling the City timeline, ticks shown.
- **T5, informational**: one ladder page, 4 s at 1080p: WebGPU against WebGL2, frames a second and peak memory.

### 12.2 How it is measured, and the bar

- **Matched runs in ABBA blocks**: the before build (A) and the after build (B) run as A, B, B, A, repeated, on the same Mac and
  copy, `nice`, one at a time, under the user's 12-18 rule: started without asking on AC with the user idle 10 minutes or
  more, or at night, and the user told after; while the user is active, told before. Four blocks for T1 (about 25
  minutes), four for T2 cold and warm (about 15), eight for T3 and T4 (a few minutes).
- **Noise**: the absolute differences between the consecutive A runs (where two blocks meet) and likewise B; their median is the
  spread.
- **Not slower**, for T1's whole render, T2, T3 and T4: the median of the matched differences (B minus A) is no larger than that
  spread. No percentage allowance.
- **Faster where promised**: T1's part render beats the whole render in every block; the ratio is reported (expected 55–65 %).
- Recorded per run: wall time from the MCP call to the job's end and the save, the helper's split (setup, load, render, verify,
  finish, hash, join), frames drawn, peak memory, `skycut_seconds`.
- On CI: a pure check plans rule 14 for 2,000 items, 500 ties and 200 shots within a generous 0.5 s (a median of three
  under 1 s since 2026-12-19: GitHub's runners take up to 0.6 s), like block 1's two-hour receipt check; the preview perf counts may not rise.
- The numbers go into `docs/reports/`; the rerun after building goes into the same report.

## 13. Past review findings, answered

- **Writer paths**: ties and recipes are timeline fields written by every save, autosave, Save As, close and Quit through
  `ProjectFileWriter`; movies and receipts are published as pairs and carried together, with no hashing inside a write (7.6); the
  commit re-checks the folder after a Save As; sync_voiceover and fixes settle before `restoreTimeline` (6.6); recovery writes
  movies and records, never moves an item.
- **Undo grouping**: a part render and a `ties` call are one step each; bookkeeping and following happen inside the change's own
  commit or live edit; recovery adds none.
- **AI context leaking**: ties come only from `follow` and `ties`, never from a call's context; the person's changes never tie.
- **Across an await**: 7.7's captures, the folder included; `follow` reads its moment inside the commit; the follow plan is computed
  inside the commit from the state then.
- **Partners and roles**: one owner per follower (6.4); clips in link groups and cues tied to speech are never tied; voice never
  lands over voice.
- **False claims**: 7.4; `followed` from the final placement; a `ties` call is never "unchanged"; a shot drawn again is never
  unchanged; a step-down is never the intended look.
- **Checks that can't fail**: the GPU group fails without an adapter unless the runner sets `SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1`,
  printed with the count not run, and runs locally before the merge, recorded in the PR; the methods group asserts the recorded
  `why`; a new field in `CueMeta` reaches the receipt's field guard (6.3); every new guard reverse-verified.
- **Hot paths**: rule 14 returns at once without ties; blocks read only their own clip; `get_status` reads a cache; measured in 12.

## 14. The PR

One PR (`feat/code-shots`): every part can go live together and none alone is worth a release. Invariants come before range
edits are switched on, and models before the tools that use them. Commits in order:

1. This plan, as `docs/plans/2026-12-18-code-shots.md`, and the step-0 report.
2. **Pictures**: value types, views, strings, `render-code-shots.sh`, perf wiring; the images go to the user.
3. Shared module: section 10's types and their `SrtFlowSharedChecks` groups; the helper's dependency.
4. **Movie and receipt as a pair**: file hashes and identities, staged publication, six distinct names, Save As carrying receipts,
   the folder re-check at commit.
5. Helper: the gated secure origin, the calibration run, the clock's GPU rules, the ladder.
6. Helper: moments at load.
7. Helper: segments, seams, the passthrough join and its proofs; recovery's segment-wise path.
8. App: the recipe and keys (format 43), step-down attempts, recovery of composites, stale guards.
9. App: ties (format 43), bookkeeping and `settleLive`, ownership, rule 14, cue re-pointing, sync_voiceover's steps, results.
10. App: set_motion `range` and `ties`, add_clips `follow`; the guide; the catalog and schema measured.
11. Receipt: snapshot, `EditMoments`, drawn again, kinds, rows, words.
12. UI: the views of commit 2 on real data; localization; plain kinds for capability messages; the no-API-names rule.
13. E2E scenario; docs: a new `docs/architecture/code-shots.md` (moments, ties, part renders, the ladder, the manual regression
    list of 15); updates to web-motion-renderer (3, 4, 9, 10, 13, 15), timeline-linkage (rule 14, the amended rules 7, 10 and 11,
    scenarios), edit-receipt (contracts 3, 5, the moments), the project file doc (v43), mcp-guide (item 22), ai-control-mcp
    (item 72), the checks catalog, must-read rows; index lines last.
14. Step-0 rerun and the acceptance report.

Codex reviews commit by commit; the PR writes timelines, project files and movies, so fix rounds go back to Codex (at most three
per problem). After the merge: the manual regression lists, then the release.

## 15. Checks

New groups in existing scripts (each in check-all already; each reverse-verified: break it, see red, restore):

| Where | Pins |
| --- | --- |
| `scripts/check-web-motion.sh` `secure` | the 8.1 proof under the production lock: one delegate URL, first load only, `isSecureContext`, every added capability off or absent; `reach` and `hostile` re-run at that URL; a view where the proof fails keeps the legacy load and reports `webgpu` unavailable |
| `… gpu` | the pattern right on every frame, frame 0 included; a visible WebGPU canvas refused; completion awaited (without it, red); every frame twice, in order and shuffled; alpha; no adapter → red unless the env says why; run locally before the merge |
| `… methods` | the meta tag, the App's choice, `MOTION_RENDER.method`; injected loss / out of memory / context loss (`SRTFLOW_WEB_MOTION_TEST_GPU=lost|oom|webgl`) step down after teardown under their own key, each asserting its recorded `why`; moments differing between attempts refused; WebGPU switched off → WebGL2 (the macOS 15 simulation) |
| `… moments` | reading, snapping, names and bounds, disagreeing instances, `hit` refused, malformed moments failing a requested render but not recovery, the no-change warning, equal across two renders |
| `… parts` | a range joined with kept samples byte-identical (a join that re-encodes goes red), retimed, descriptions and colour/alpha extensions equal, seams decoded; a seam change (`seams_differ`), a see-through range in HEVC, a mismatched description and a replaced base refused; file hashes and staged publication; segment boundaries and alpha marks reproduced by recovery; caps |
| `scripts/check-motion-placement.sh` `shots` (own process and watchdog) | `follow` and `ties` and their refusals; a `ties` call noted as an edit; following on re-render, move, speed, split; ownership against V1 ripples and drags; switch off (bookkeeping still runs) and on; before 0:00; voice over voice; sync_voiceover moving a shot; cue re-pointing; range end to end with a failed publication, a concurrent clean-up, undo / redo, reopening after Save As, autosave and Quit, a Save As during the render; an unjoinable composite left missing; parameters carrying `duration` refused |
| `scripts/check-timeline-snap.sh` group 1n | the order of 6.4 on plain states (rules 5, 6, 10, 13), half-open splits, re-pointing, upkeep cases, offsets, `settleLive`, the performance bound |
| `scripts/check-project-file.sh` | the v43 gate for ties (clips, items, cues) and recipes, round trips, older and newer files |
| `SrtFlowSharedChecks`, `scripts/check-edit-receipt.sh` | the shared rules; moments, near moments, drawn again, narrowed part renders, kinds; the `CueMeta` field table; the JSON unchanged for receipts without code shots |
| `scripts/check-mcp.sh` | the catalog ≤ 100,000 and set_motion's schema ≤ 4,500 bytes, both measured; `range[]` in the time paths; the guide's new sections and names |
| `scripts/check-e2e.sh` | through the real MCP helper: a page with moments, an effect with `follow`, a range render, the receipt |
| `checks/web-motion-wiring.sh`, `checks/timeline-drag-wiring/linkage.sh`, `checks/MCP/motion-wiring.sh` | one base URL, used only for `webgpu` attempts; the clock's wrappers; joins only in the helper; bookkeeping in `settle` and `settleLive` outside the switch, rule 14 and ownership only inside `follow`; receipts published after their movie; deleting movies only `deleteMovie`; linkage.sh's two literal greps (Fact 19) updated and re-verified |

Must stay green: every group of check-web-motion (pure, clock, normal, alpha, format, scale, hostile, reach, memory, load-memory)
and of check-motion-placement (core, official, formats, cleanup, again), check-project-file, check-project-versions,
check-edit-receipt, check-timeline-snap, check-mcp, check-e2e, check-e2e-gui, and CI's preview perf step.

**Manual regression list** (in `code-shots.md`, before each release): on this Mac (macOS 26), a WebGPU page rendered, then with
the GPU busy enough to fail (step-down said in plain words); a range render of a real City shot, played across both seams; a tied
effect, narration and subtitles following a re-render; a project copied to another folder and range-rendered there; a clean-up,
then Render Again of a composite. The macOS 15 path stays untested on a real Mac (2, item 7).

## 16. Acceptance (on the step-0 copies, by the scripted client)

1. **City 3D**: City 29's 3D page gains moments; a whoosh lands on one with `follow`; a narration line already there is tied with
   `ties`; a range render of a second-half change keeps frames 0–119 byte for byte with the seams checked; a moment it moves takes
   the whoosh and the narration with its subtitles along in the same step; one undo takes it all back. After quit and reopen the
   recipe and ties are there; with the movie deleted, recovery rebuilds it drawn the same; after a clean-up, Render Again does. A
   change that reaches the seams is refused and changes nothing; one further out stays the earlier page's frames, as the result says.
2. **The glass** (One Second, "01s · glass"): the page gains a `shatter` moment; an impact lands on it with `follow`; the glass
   becomes amber (a whole render): the moment and the impact don't move, and the receipt says so.
3. **The ladder**: a ladder page draws with WebGPU on this Mac when 8.1's proof holds, and with WebGL2 when WebGPU is switched off or
   the proof fails (the result says why); an injected device loss steps down and says why; no string the person sees names an API.
4. **Time**: section 12.2's bar.

## 17. Not covered

- Blender and photoreal shots: a later block; drafts first is decided for them.
- Block 3 (retakes, swapping a take, the 口播 branch): on the user's word.
- The person tying things by hand and rendering part of a shot from the inspector (2, item 7); `follow` on `set_text` (texts use
  `ties`); motion-preset groups as followers.
- Numbers heard in narration against a shot's numbers (item 13): deferred to keep this block smaller.
- Draft renders of code shots: step 0 shows whether drawing time dominates.
- Official templates declaring their own moments (they get `hit`); a narration-to-shot graph (MCP-21); picking what lies at a point.
- Windows: the contract is engine-neutral and the rules are in the shared module; the WebView2 adapter comes with that work.

## 18. Risks

1. The secure load may not be provable on this WebKit (then no WebGPU here: WebGL2 and 2D, reported; the lock is the user's call).
2. WebGPU may have no adapter on CI's virtual machines (explicit, never silent).
3. The macOS 15 path is untested on a real Mac (no such Mac; CI is macOS 26): only the simulation and the calibration stand for it.
4. Separate encodes may differ in format description (then the range is refused; the parts group measures how often).
5. Fixed costs may eat a part render's gain on short or light shots (the bar uses a heavy City shot; the guide says when it pays).
6. Catalog room: 328 units free, about 424 needed before the cuts in 6.2.
7. Recovery of a composite with several sources loads more page instances (three for the newest, one for each earlier).
8. 4 s of script a frame may be tight for heavy GPU frames (kept; revisited with T5).
9. Known limit: speech-duck keys on music (`duck_others_db`) don't move when rule 14 moves narration; the receipt shows the moved
   narration, and the AI sets the duck again.

## 19. Questions for the user

1. **The pictures**: moment ticks on the shot, the mark on tied items, the inspector lines (taste). Shown with commit 2; without an
   answer the rendered proposal stands. (The scope and macOS 15 questions were answered on 12-18: 2, item 7.)

## 20. Review (Codex gpt-6.2-sol at xhigh, 2026-12-18, once; verdict revise first)

Each premise was checked in the code before the design changed; all eight held as stated. A fresh verifier then checked the
revision against the review and the code, and its confirmed points are worked in.

1. **Movie and receipt as a pair.** Confirmed: the receipt is written before the rename and counts entries
   (`WebMotionCache.swift:92-117`); a same-key install replaces a used movie (`WebMotionCacheFiles.swift:57-63`); Save As keeps the
   generation (`VideoEditProjectSaving.swift:323-345`). Changed: 7.6 (file hash and identity, staged publication, distinct names,
   no hashing inside a write, old receipts kept, no re-publishing over a valid movie, the folder re-check), 7.5 (the base in the
   key), 7.7, commit 4 before range edits, the checks in 15.
2. **One owner per follower.** Confirmed in `followMain`, its single landing pass and `attachments`
   (`VideoEditTimelineLinkage.swift:218-240, 268-274, 373-392`) and sync_voiceover's empty report (`AIVoiceoverSyncTool.swift:121-135`).
   Changed: 6.4's order (bookkeeping always, ownership before any rule moves, one collision pass, no trimming before 0:00, voice
   across tracks after every move), 6.6 (sync_voiceover's steps and report; fixes' collateral against hands-off ranges).
3. **Explicit ties.** Confirmed: `EditOrigin` names a context, not an intent (`EditOrigin.swift:25-29`); rule 11's coverage and split
   limit (`VideoEditTimelineCaptionSource.swift:17-20, 49-66`). Changed: 6.1–6.5 (`follow`, a `ties` call of its own, offsets,
   upkeep that keeps a tie through a volume edit, the switch turned back on, half-open splits and re-pointing, link groups excluded,
   exactly which cues follow narration, standalone cues and their translations, speech cues never tied). The catalog is paid for in
   6.2. Decision 1 holds: effects, subtitles and narration follow.
4. **The join's proof.** Confirmed (`MovieReadBack.swift:14-31, 53-67`, `FrameEncoder.swift:68-82`). Changed: 7.3's passthrough
   proofs and refusal instead of a second encode, 7.4's claims, 7.5's segment boundaries and single method, 7.7's recorded-method
   recovery and the unjoinable composite. Decision 3 holds: an explicit render still tries the best look.
5. **The secure origin's gate.** Confirmed: the probe's view had neither the rules nor the lock. Changed: 8.1 (only for `webgpu`
   attempts, proven by a calibration run per WebKit and Mac under the production lock, every added capability controlled or absent,
   else the legacy load and a report; any exemption the user's), no renderer bump. Decision 4 holds: the secure URL and the
   offscreen copy ship, gated.
6. **Claims that match the evidence.** Confirmed (`AIMotionRequest.swift:26-68`, `FramePasses.swift:191-196, 264-279`,
   `EditAssetKeys.swift:40-44`). Changed: 7.1's validation of the merged record and bounds, 5.1 (random access, method-free moments),
   5.2's attempt comparison, 7.3's `seams_differ`, 7.4, 16's corrected promise, 6.4's final-placement report, 9's "drawn again".
7. **Capability and retries.** Confirmed: a job holds the Mac awake and counts time (`AIJobs.swift:96-130`). Changed: 8.2 (page-owned
   completion, closed bitmaps, one frame in flight), 8.3 (adapter features and limits in the key, known before the render; a step-down
   after teardown, classified failures only; ranges keep the recorded method), 8.4 (a calibration run; `get_status` cache-only;
   macOS 15 untested on a real Mac, as decision 7 records), 8.5 (full repeats, shuffled order, alpha).
8. **Acceptance and scope.** Confirmed (`MCPTimeArguments.swift:101-122`). Changed: 7.1's checks before queuing; 12.2's ABBA blocks,
   the A–A spread as noise and no percentage allowance; benchmarks through job completion and save, landing and drawing; 14's order;
   the numbers heuristic and preset-group ties deferred (17); still one PR.
