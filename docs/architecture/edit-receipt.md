# The edit receipt: what a round of edits changed, checked from the timeline

> Since 2026-12-17 (PR 1 of the [edit receipt plan](../plans/2026-12-17-edit-receipt.md): the AI reads the receipt); since
> 2026-12-18 PR 2 part A: who made each change, hands-off ranges, the receipt's fixes and the one path that applies them; PR 2
> part B: the round's receipt in the AI banner's popover and watching its spots; since 2026-12-19 (code shots, block 2): the
> moments section (contract 22). **Read before changing** the shared module
> `Sources/SrtFlowShared`, the receipt's adapters
> (`EditSnapshotAdapter`, `EditSnapshotSettings`, `EditCutVerdictAdapter`, `EditContentHashes`), the word index
> (`ProjectWordFile`, `ProjectWordStore`, `ProjectWordIndexing`, `EditReceiptTranscription`), the rolling baseline
> (`EditReceiptBaselines`), `get_timeline changes=true` (`EditReceiptTool`, `EditReceiptAnalysis`), who made a change
> (`EditOrigin`, `AIRound.noteCommit`), hands-off ranges (`HandsOffRecorder`, `ProjectHandsOff`, `EditHandsOff`), the fixes
> (`EditFixes`, `EditFixRules`, `EditFixDryRun`, `EditFixLedger`, `EditFixApply`, `EditFixApproval`), how a change settles
> (`TimelineSettlement`), the popover's receipt (`RoundReceiptStore`, `AIRoundReceiptView`, `ReceiptRows`, `ReceiptWords`,
> `EditReceiptKinds`, `EditReceiptCounts`, `EditReceiptRows`), watching its spots (`SpotPlayer`, `PlaybackStop`), a code shot's
> part of it (`EditSnapshotShots`, `EditMoments`, `EditMomentContext`, `EditMomentGroups`, `EditMomentShots`, `EditMomentItems`,
> `EditMomentLineage`, `EditPlaybackMatch`, `EditMomentTies`, `EditNearMoments`, `EditMomentSpots`, `EditReceiptMoments`,
> `EditFollowedRuns`, `EditSnapshotShotsAdapter`, `EditAssetKeys.motionProofs`), or anything they read: the audio engine's segment
> list, transition handles, link groups, the cut judge, code shots' moments and ties ([code shots](code-shots.md)).

## 1. What it answers

`get_timeline changes=true` answers "what changed since my last look?" for one project, instead of the whole timeline:
output changes; words lost, added, clipped or maybe clipped, and unknown; every new cut with the cut judge's verdict on each
side and a click hint; pictures out of step with their own sound; replaced sound; subtitles that no longer match the words
heard; added material at another frame rate; every run change with its times; the runs proven unchanged; spots to watch;
what could not be checked; the fixes that keep every heard word (ready, with the revision to apply them by, and held, with
why); a summary line; its time. `since=<version id>` compares with a saved version instead. The guide's wording:
`skycut_guide topic=get_timeline section=changes` and `topic=edit_clips section=fixes` (`MCPGuideTimelineEditTopics`,
`MCPGuideBatchTopics`).

## 2. Where the code is

- **`Sources/SrtFlowShared`**: Foundation only, no dependencies, fed plain values (the Windows plan's shared module).
  Snapshot types (`EditSnapshot`), runs (`EditRuns`), in-order matching (`EditRunMatch`), the diff with output and items
  (`EditDiff`), moves and holes (`EditMoves`), pairs (`EditPairs`), words (`EditWords`), cuts (`EditCuts`), the receipt and its JSON (`EditReceipt`,
  `EditReceiptParts`, `EditReceiptSummary`), the tolerances and seam rules (`EditTolerances`). Checked by
  `SrtFlowSharedChecks`.
- **The App's adapters**, which hold every Mac-side rule and pass its results in: the snapshot from `TimelineState`
  (`EditSnapshotAdapter`), settings in canonical form (`EditSnapshotSettings`), content hashes (`EditContentHashes`), the
  word index, the cut judge and levels (`EditCutVerdictAdapter`). `FrameGrid`, `TranscriptLedger` / `TranscriptCacheEntry.merge`,
  `AICutCheck` and `AISpeechCutPoints` stay where they are: the module never holds a second copy of a rule.
- **PR 2's pieces**: in the module, what an edit touched and the hands-off test (`EditHandsOff`), the fixes offered and held
  (`EditFixes`) and the dry run's test (`EditFixRules`, `EditFixes.refusal`); in the App, who made a change (`EditOrigin`), the
  hand edits recorded (`HandsOffRecorder`) and stored (`ProjectHandsOff`, project format 42), the dry run (`EditFixDryRun`), the
  latest read's fixes (`EditFixLedger`), the one apply path (`EditFixApply`) and asking by permission mode (`EditFixApproval`).
- **PR 2 part B**: in the module, each English reason's kind (`SpotReason`, `HeldFix.Reason`: `EditReceiptKinds`), the
  person's counts (`ReceiptCounts`: `EditReceiptCounts`) and the rows' groups, lead reason and order (`EditReceiptRows`); in
  the App, the popover's read and what it shows (`RoundReceiptStore`, `AIRoundReceiptView` inside `AIActivityDetails`), its
  rows (`ReceiptRows`), the kinds in the person's words (`ReceiptWords`), the spots played (`SpotPlayer`) and the master
  clock's stop before the end (`PlaybackStop`, `PlayerClock.stop`, kept through a rebuild by `PlayerClock.placeBack`); SkyCut's
  own time per round in get_status (`AIRoundTime`, plan section 10).
- **Code shots** ([code shots](code-shots.md), plan section 9): in the module, the snapshot's code shots, ties and heard voices
  (`EditSnapshotShots`), the moments section (`EditMoments`; which moment is which `EditMomentGroups`, which movie's frames a
  piece shows `EditMomentShots`, every item there is `EditMomentItems`, who holds a tied second after the round
  `EditMomentLineage`, which copy of one file is which `EditPlaybackMatch`, ties `EditMomentTies`, the runs of what followed
  `EditFollowedRuns`, what is made once per diff `EditMomentContext`, what sat on a moment `EditNearMoments`; its JSON
  `EditReceiptMoments`, its spots and summary `EditMomentSpots`); in the App, their values from the timeline's records
  (`EditSnapshotShotsAdapter`: the moments through `MotionMomentTimes`, the ties, anchors, voices and followers through
  `TimelineMomentFollow` and `CaptionSourceFollow`) and what the movies' own receipts prove of a part render
  (`EditAssetKeys.motionProofs`, `WebMotionReceipts.bound`: read only).

## 3. Contracts (each must stay true)

1. **The module imports Foundation only**, asks no platform (`#if os`, `canImport` of an Apple framework) and has no
   dependencies. `checks/shared-module-imports.sh` (with `--self-test`) pins it, reading the imports with Swift's own parser
   (`swiftc -frontend -dump-parse`, every `#if` branch included; a file it can't read, a directive sharing its line with a
   comment or code, or no swiftc, is red); it is a proxy, the real proof is a build on another platform (the Windows work,
   step R1).
2. **Sound runs come from the audio engine's own list of what plays** (`AudioEngineConfig.make`, fed the raw state: it expands
   transition handles itself), each with its effective level (master × track × clip at its loudest). A muted master or a track
   at 0 means not heard. `SubtitleAudibleClips` ignores faders and is not used here. Picture runs come from the render copy
   (`expandingTransitionHandles`), hidden ones marked. Every edge's fade and animation windows, picture and sound, are the
   render copy's as well (a black fade between touching shots is two fades there, its transition gone); the person's own
   clips give only their own source windows.
3. **Media identity is the content hash**, never the path: a relink or rename is no change. A still is its PNG, an upscaled
   clip its original file plus `upscale.sourceOffset`, a web-motion clip its page (the record without provenance). Each
   side is resolved from the files' identities captured with it (`EditAssetKeys`: path, inode, device, size, time, stat'ed
   off the main thread when the baseline or the frozen "after" was taken; for `since`, a file touched after the version was
   saved, by its modification or status-change time, counts as not captured, so an older take renamed or copied into place
   is unproven): the "after" side's files are hashed only as they were frozen, and a digest of a file
   that changed while it was read is never given; the "before" side takes the hash of the very file it captured (the same
   file now, the hash this Mac remembers for it, or the same file object renamed). Anything else is unproven: compared by
   path, named under `could_not_check`, and never counted unchanged. For `since`, a file the version loader found
   elsewhere (a bookmark, the relative path, a file of the same name) is unproven too (`LoadResult.relinked`). The levels a
   cut is judged by must come from the frozen version of the file: only a whole reading carries the identity of the file it
   was read from, checked at its end (`WaveformPeaks.fileIdentity`: none on a part, none when the file changed during the
   read); another version is read again once, else unheard, and a file with no frozen identity (the files whose sound plays
   are frozen too, and so is every code shot's movie) is never trusted. A code shot's page is its identity, but not all of it: the
   same page under another movie key (another method, another rendering environment, another adapter or fonts: the record's
   `provenance.fingerprint`, else the key in the movie's file name) was drawn again, a change (`moments.drawn_again`), never counted
   unchanged, whichever clips the matched runs are (`EditMomentShots.sameMovies`, second for second; contract 22). In a recipe of parts,
   what each part looked like as drawn is its movie's too, not the page's: a composite recovered on another system was drawn again.
4. **Runs join only at a neutral edge** (continuous on both axes within the epsilon, same asset, speed, settings and link
   relation, both heard or both shown, no fade or transition at the join): a split that changes nothing is no change, one
   that moves a fade to the cut is. Link relations count what a clip is linked to (pictures, sounds), never raw group ids.
5. **Matching is in order** per track (a longest common subsequence over exact content keys, ties to surviving clip ids).
   A matched run's shift is explained only by material removed or added before it on its track, by exactly the timeline
   seconds its coverage gained or lost, overlaps counted once (a ripple; a centred dissolve adds none, a dissolve the magnet
   packed its overlap), or by none (the gap took them; a settings change adds none), or by V1's picture under it (linkage
   carries what sits on a shot); explained shifts are moves, not changes (the user's decision 2). Only a shift explained on
   the run's own track is the measure for the runs after it: one the picture explains is not (an effect left where it was
   behind one carried with its shot is no move), but a run moved just as much as the one before it that the picture carried
   is carried along too (where the picture under it changed, its shift isn't known), until a shift is explained on its track.
   A shift nothing explains (a gap that only grew or shrank) is reported under `moves` with the edges that moved, never as
   "No changes", and its runs are not counted unchanged; the spots mark those edges, not the whole gap (`EditMoves`). A tied
   item that moved with its code shot's moment (tied to the same moment of the same shot by the same offset before and after, itself or
   the one whose tied second it took over; on it both times; and moved whole, by exactly as much as the moment) is explained like what
   V1's picture carries, a run or an item alike (`EditDiff.followed`, listed under `moments.followed`), and so is each line and
   translation that moves with one when it was there before and moved as much; neither is a measure for the runs after it. One tied
   again where it stands followed nothing. A clip that kept to its moment, which moved or not, is the same run wherever it is now
   (`EditFollowedRuns`, known before the tracks are matched), so two effects alike that go past each other are never read as each other.
   Such runs hold the ones around them in place, as themselves only, when they stayed or moved in step with them, and are left out of the
   others' matching when they went past them: whichever leaves more of the others as themselves.
   One that went past others on its track (`EditTrackDiff.crossed`) counts as unchanged, in no move, reorder, edit or spot; one that met
   another clip and landed on another track is a `moved_lane` change, from where it was to where it is. Only a part of a narration that
   leaves its neighbour's run, or joins it, still changes the runs: `changed`, `added` or `removed`, beside `followed`.
   A code shot's part render changed only the frames it drew when the movies' own receipts prove it (`EditAssetKeys.motionProofs`):
   the one bound to the very file the "after" was taken with says it kept every other frame byte for byte (`kept_byte_for_byte`
   true, its `base` and the ranges it drew) of the movie that the receipt of the very file the "before" was taken with binds to that
   digest; and the piece neither moved nor otherwise changed (its settings, edges and level as they were). Its run change carries
   `redrawn` (those timeline seconds in all the run renders: a transition's share past the clip's own edges too, and where that holds the
   movie's first or last frame, with that frame) and its spot covers only them; the kept seconds are byte for byte what was there
   (`moments.part_renders`). Anything less (a recovered composite, which draws every frame again whatever base its recipe names; a
   movie replaced or cleaned up since; a receipt from before code shots; a clip whose record knew no moments, since an explicit whole
   render may have drawn its movie again in its place before the first baseline looked, right after the round's first commit), or a shot
   also moved: the whole shot changed. A run is `changed_by_neighbour` only when its own media stayed too.
   A hole that material removed or added opened or closed between two runs that stayed, on V1's picture or a sound
   track, is reported under `gaps` with the seconds of nothing before and after. Two runs swapped are a change. One frozen
   word revision serves both sides.
6. **Subtitles are checked where their heard words changed** (the original track, cues drawn): music, effects, ambience
   and objects (each sound's role, as the delivery checks name it: a saved role, else where it came from) carry no words,
   so without word data they don't stop a line from being checked, and nothing of them is asked for words or transcribed
   (no language detection on them); speech without words leaves a line unchecked, and a line near a change is then named
   under `could_not_check`.
7. **Words count per playback** by raw midpoint; a word heard as often after as before is neither lost nor added. A
   playback cancels against what it lives on in first, then the rest in time order: of two repeats, the deleted one loses
   its words even when the other was changed.
8. **Cuts are the new edges only**: an edge is old when the same material met the same way before (with the same fades
   and transitions), wherever it sits now, and each edge before stands for one edge after (a duplicated cut is new). A
   join inside one continuous stretch of a file is no cut. Verdicts come from the same judge as `cut_speech` and
   `listen cuts=true` (`AICutCheck.side`, `speechJudged`) on the original position, with the frozen revision's words, but
   without their snapping tolerance (a cut is in a pause only inside it); the index must cover a second around each new
   side, inside the file, on sounds that may carry words (`EditReceipt.missingWords`, transcribed first), else its words are
   unknown. A word split on both sides of one cut is named once, its text trimmed.
9. **Reading changes nothing**: it starts no round and writes no timeline. The only write it may cause is words into the
   word index, by its own transcription job.
10. **The rolling baseline** is captured where the timeline's state is written (`VideoEditProject.state`'s didSet →
   `documentDidChange(from:)`), so jobs landing outside router calls count; it moves only to what a completed read compared,
   only forward, per document generation; after a restart or a new document there is none (`no_baseline`, asks for `since`).
   It stays for a retry only when the transcription slot was busy; a recognizer that failed says so and the baseline moves.
   It carries the offsets pairs are known in step at (contract 13).
11. **Off the line**: the call freezes its inputs and lets the project's line go before its first await
    (`AICallLines.letGo()`); the router times it like a slow look (about 25 s from arrival, then a job of kind `changes`).
    Its work stays off the main thread too: the files' identities, the word scan, the snapshots and diff, the cut judge's
    levels and verdicts (`EditCutVerdictAdapter` is not on the main actor; only the waveform request hops there), the
    receipt; the harvester's transcript cache writes go in order on their own queue. A read whose words a later read can
    still get (the transcription slot busy) keeps the baseline, so that read compares the same change again; a recognition
    that failed is not retried (it would fail the same way: contract 10), and a stretch whose language couldn't be told is
    remembered for the run as the very request that failed (each stretch's file by content hash and its window in the
    identity's seconds, in order): that request is not sent again, and the read says at once its words stay unverified;
    detection listens to one probe of a request, so any other request is sent, a narrower window or another batch included.
    Cancelling a read stops the transcription it started, and only that one. `since` reads the version without writing
    anything (no motion marks).
12. **Every stored field is seen or left out on purpose** (`EditSnapshotFields`): each field of `TimelineState`, `EditClip`,
    `EditLane`, the subtitle cue, document, companion and each line's meta, texts, shapes, filters, a code shot's record, what its
    movie records (its method and moments too) and a tie is a setting (canonical form), compared in its own way (named), or left out
    with the reason; `scripts/check-edit-receipt.sh` is red while a field is missing from
    its table. So a new field is reported once someone says how it shows, never silently "unchanged". Numbers are compared
    as numbers before they are printed (a master moved by 0.0004 shows); the layer order by the lanes' own ids. A picture
    edge carries the transition's kind and the entrance or exit animation (a split leaves them at their ends); both subtitle
    tracks, each cue's hiding and its place among the lines drawn with it (its source's lane orders them: cueMeta), and the
    subtitles' visibility, layout, styles and highlight are compared, whole values before any description is shortened.
13. **Pairs are followed by lineage** (`EditLineage`): a run lives on in the runs keeping one of its clips, else in the run
    matched to it unless another run keeps that one. A pair is checked piece by piece: every run its picture lives on in
    against every run its sound lives on in, over the media both play, placed where that media was before the round, so
    neither a run that stayed, a repeated take nor a copy laid in its place vouches for one that moved. The runs that stand
    for the clips are compared as they are, each only with runs of its clips' link groups before the round where those are
    known (two linked pairs of one take that now share media are not each other's); a new run of the same media (a split's
    new half, a copy) only with what it is linked to, and new runs that disagree are `unverified`; a run of the pair left
    with no counterpart while the other side still plays is `unverified` too. Clip by clip, a picture clip and the sound
    clip it was linked to, both still there, no longer in one link group are `unlinked` (joined pieces can swap partners). None of their runs counts as unchanged. Words in a run matched by content count as settled
    only when a clip of it stayed; otherwise they go through the lineage (the deleted twin loses its words, not the moved one).
    A picture and another file's sound in its link group (a voice change) have no offset of their own: a pair the "before"
    holds drifted is judged by the offset it is known in step at (`PairInStep`, kept with the rolling baseline: each drift a
    read finds, each resync applied, a `since` read's too unless the rolling reads know the pair already, and a pair still as
    the "before" held it, under the clips it lives on in now), but only for the same clips playing the same media (content
    identities) at the same speed mapping: a file replaced under a clip has an offset of its own, and a pair known in step only
    at another speed mapping has none: its change reads unverified, with no resync (Codex CXRCPT11). Comparisons with a saved
    version (`since`, the popover's read) use the known offsets too, without moving the baseline. Put back (fixed or undone)
    the pair reads in step and nothing is offered; left as it was it is nothing new; moved further it drifts against that
    offset, and its resync goes there. So a fix is never offered back (acceptance 13.5 item 1, Codex CXRCPT10 finding 1). The
    JSON's `offset_before` and the why say what the "before" held, so the direction is the one observed; the offset a resync
    puts back travels apart (`SyncFinding.inStepOffset`, not in the JSON).

14. **Who made each change** is marked as it commits (`EditOrigin`, asked by `documentDidChange` for every change that really
    changes the timeline): the AI's, under an AI call context for the project with its round; otherwise the person's: a hand
    edit (drafts and fields being typed included: they are settled with no call context, by every save and before a round undo or
    going back to a version, there as an undo step of their own; a draft typed over a change since it began would be dropped by
    settling, so there it is left pending, its field too: a round undo or going back that puts back the text it began on goes
    ahead and the draft commits right after its restore, as the person's own undo step, its field left open; any other
    refuses, `user_typing`, never saying to finish typing, which drops it: the banner says to copy the text first, the AI
    waits until the user says it is safe), their undo or redo, or a saved state put back outside an AI call
    (`restoreTimeline`). A round with a change that is not its own (a hand edit, a state put back, a job of
    another round; not the person's undo or redo) is never undone as a whole, by the AI's `undo round=true`
    (`changed_during_round`) or by the banner's Undo This Round (B139,
    [case](../bugfixes/2026-12-18-round-undo-takes-back-hand-edits.md)).
15. **Hands-off ranges**: every hand edit (a burst of them is one, closed after a second's rest with no gesture open, or when
    anything else commits) is diffed with the shared snapshot code off the main thread, step by undoable step (a gesture's
    ticks are one step), so the ranges are the union of what every step touched and an undo never uncovers an earlier step's
    edge; media keyed by the hashes this Mac remembers, into what it touched (`EditHandsOff.ranges`: asset plus the media's own
    seconds; a run removed, added, reordered or slid on its own whole; a run that kept its clip and mapping only where its ends
    or their fades changed; a ripple's explained shift nothing). They are kept with the project (format 42, beside the
    timeline, never in it: undo never takes one back; a range is never removed), every save and Save As settles them right
    before taking its snapshot (again until no burst is open and no diff runs) within the write's deadline (a media drive
    holding a diff makes the save "not responding", and close and Quit wait for it as for the write; only a document with a
    file's: an untitled one's diffs are no save's) and writes nothing when another document was opened while it waited, and
    no automatic fix touches one: a fix whose own span or any media its dry run touches meets a range (ends included; a range
    kept by path is placed by the file's identity once known, one whose file is gone meets every asset, and a range or a touch
    whose identity isn't proven meets every asset over its seconds) is held. The person's undo, redo and restores record nothing (what they
    bring back was recorded when made). A damaged stored range (a key without ranges included) holds back every fix. The
    ranges name media files but use none: readers of a project file's uses read past them (`ProjectHandsOff.fileKey`; the
    motion clean-ups, [case](../bugfixes/2026-12-18-hands-off-ranges-kept-motion-movies.md)).
16. **Fixes keep every heard word** (the user's decision 3): only a cut on speech moved to the judge's own suggestion inside a
    measured pause within its 0.3 s reach (hard edges; the words known there; no word's midpoint crossed, none cut at the new
    place), the shortest fade the audio-fade clamp allows on the loud side of a hard edge with a click hint (10 ms; never a
    crossfade), and a picture's sound slid back to its offset from before the round (same speed, neither trimmed, the edges as
    before). Each is dry-run on a copy first: edit_clip's own edit (a cut on V1 with its ripple, so what follows makes room or
    closes up; elsewhere an overlap holds it), the whole settled transaction (`TimelineSettlement`, the one `perform` runs), the
    shared diff; refused when it changes anything beyond its own span (only a cut's ripple may change the
    length), opens black on V1, touches a hands-off range, loses or adds a heard word, or leaves the pair out of step. Every
    sound whose window it moves (linked partners included) keeps the proposal's word test (no known word's midpoint crossed,
    no known word cut at the new edge, whatever its role; a sound that may carry words also needs its words known there), and
    against the state just before it no fix moves a sound against a picture it is linked to (their mapping, out of step before
    or not), opens a gap or makes an overlap at a seam other than the edge it moves (any track), or moves a clip with a fade, a
    transition or an animation at either edge, or a cut on a clip whose linked clip's edge sits apart from its own (J/L).
17. **One path applies them** (`EditFixApply`), for the AI (`edit_clips apply_fixes=<revision>`: full access applies at once,
    request approval answers `needs_confirmation` with the list and a `confirm_token`) and for the banner (`fromBanner`, either
    mode, on the project's line). **Each reader keeps its own latest fixes** (`EditFixLedger.Reader`): the AI's reads and the
    popover's (contract 18). `apply_fixes` takes only the AI's latest revision and "Fix these" applies only the popover's, and
    only the list the popover showed (its revision bound at the click: a newer popover read replacing it makes the click stale,
    nothing is applied and the popover reads again), so a
    popover read never makes the AI's still-current revision stale and the AI's next read never replaces the popover's;
    applying either changes the project, and the other then fails its "still equal" check below. A late read of an older
    document never replaces a newer entry (generations only grow); right before the commit the entry is still the reader's
    latest, none of it applied. Right before the commit and after every wait: the same document, Stop not pressed, no job
    that lands on the timeline running, no gesture or draft open, the same Linkage switch, the project equal to the revision
    (exactly, or in canonical form, made then, never on every read) and its media files the ones the read was frozen with
    (`EditAssetKeys` identities: a file replaced at its path leaves the timeline equal); anything different applies nothing
    and says to read again. The dry run runs again on the project as it is with the latest hands-off ranges; the state
    before is saved as a version (`before_fixes`); the fixes land as one undo step of their own ("Apply AI Fixes"), the
    settled state the dry run checked, adopted as it is, as the round's own change; the round counts them
    (`AIRound.fixedCount`, the popover's "Fixed").
18. **The popover reads the whole round** (`RoundReceiptStore`): the AI's reads compare with their last read, so they show part
    of a round; the popover's read is `since` the round's saved starting point (`AIRound.beforeVersion`) through the AI's own
    read (`EditReceiptTool.read`: there is no second way to make a receipt), and like every `since` read it leaves the rolling
    baseline alone. A round shows a receipt only when it began on the document open now (`AIRound.belongs`: another file opened
    into the window keeps the short id and the round, whose version id would be looked up in the new document's folder). Its
    starting version is an id of the project's folder of versions as it is now: when the project's file moves (Save As, a save
    that followed the moved file), the round saves its starting point again in the new folder, dated when it was first saved
    (`AIRound.projectMoved`), and names that one, none when it can't (no receipt): the new folder's v1 may be the round's end.
    The round keeps the folder its starting version was saved in, and names it only while that is still the project's folder
    (`AIRound.startingVersion`: a file moved behind a symbolic link keeps its path but not its folder): none until a save that
    follows the file carries it. Another file opened into the window starts no round: a round still working goes idle, and the
    new document's first change begins one, its snapshot taken then.
    The read looks the id up in the same turn it reads, and reads nothing once another document is open. A
    read starts only when the person opens the popover, and only when there is no popover read of the project as it is now
    (the timeline changed since, a new round began, another document is open); it waits its turn on the project's
    line, freezes what it reads and lets the line go, and its analysis runs off the main thread. It is no AI call: it starts,
    extends or notes nothing on the round and is no AI job. Meanwhile the popover says so quietly and the last receipt stays;
    the receipt is kept until the next round starts. A read lands only for the live round, that document and the timeline it
    froze; anything else is dropped and, with the popover open, read again. Reads run only while the popover is open: closing
    it cancels a read still running (only its own transcription stops: contract 11; words already written stay), so a popover
    read never holds the shared transcription slot while nobody looks, and the next open reads again. Nothing opens by itself;
    there is no toolbar button.
19. **The person's counts are defined once** (`EditReceipt.counts`, the summary line counts with the same numbers):
    - *changed*: what the round changed: the whole film's properties, every run change, runs moved against what is around
      them, holes opened or closed, texts, shapes, filters and subtitle cues (`output`, `changes`, `moves`, `gaps`, `items`);
    - *fixed*: the fixes applied in the round, by the AI or the person (`AIRound.fixedCount`), kept with the round until the
      next one starts (a later read's ledger entry starts with none applied);
    - *needs a look*: each cut with a side on speech or on other sound, a click hint, or a word it splits (once per cut), a
      split word at no listed cut, each picture out of step with its own sound or no longer linked to it, each replaced sound
      that needs a look, each subtitle that no longer matches, each clip added at a frame rate that doesn't fit;
    - *unverified*: the parts SkyCut could not check (`could_not_check`).

    Each spot reason has the group these count it in (`SpotReason.group`, `EditReceiptRows`): needs a look (a cut with a side
    on speech or other sound, a click hint, a split word, a pair out of step or unlinked, a replaced sound that needs a look,
    a subtitle that no longer matches, a frame rate), unverified (a cut not measured, a pair not told apart, a replacement that
    doesn't cover its span: `.replacedSound` carries its status), or plain (an edited or moved track, an item, a cut in a quiet
    spot or at the file's own edge), and a code shot's (contract 22): a tied item off its moment, an item no longer on one and a
    simpler drawing need a look; a moment that changed, a shot drawn again and a tie made, removed or changed are plain and count
    under *changed* (`ReceiptMoments.changedCount`, `needsLookCount`). The banner's header says the AI's own count as edits ("made N edits": `changeCount`, its
    changing calls), so it never reads like these places.
20. **The person never reads the AI's English.** A spot's reasons, a held fix's why and "Fix these"'s why are text for the AI;
    each has a kind beside it (`SpotReason`, `HeldFix.Reason`: the English is made from the kind, so the AI's JSON is what it
    was and the kinds are not in it; `EditFixApply.BannerRefusal`), and the popover says the kinds in the app's language
    (`ReceiptWords`; every string in every table). **One time per place, problems first** (`ReceiptRows`; the user,
    2026-12-18): a spot's row names its lead reason (the first by priority: every needs-a-look reason before every unverified
    one before every plain one, then a word cut, sync and sound, subtitles, clicks inside a group) and shows that reason's own
    time (the change itself, unpadded, clamped to the film: `SpotMark.at`), never the spot's padded start; a held fix's row
    shows the fix's own time. The rows come by the lead's group, then its time, ranked from every spot (`EditReceipt.allSpots`,
    not in the JSON), past the twelve the JSON lists too; the first four are shown and every other spot counted once. A merged
    spot keeps each kind (a replaced sound that needs a look beside one not verified reads the same and keeps its own group),
    while its JSON reasons stay deduplicated by text. A row's help lists all its reasons, each said once.
21. **Watching the spots** (`SpotPlayer`): a click on any row (a spot or a held fix) lands a spot's padding before the time it
    shows, never before 0 (`EditTolerances.landing`), paused, with a positioned seek, so Play shows the change coming;
    "Watch only these spots" plays every spot the rows rank (`EditReceipt.watchedSpots`: past the twelve the JSON lists too;
    a receipt read back from JSON, the listed ones) one after another, in time order, each from its start to its end (a
    second around what changed), every start a positioned one (placed and primed before Play starts sound and picture together:
    [playback start](playback-start.md) "A stop before the end"), every stop from the master clock's own tick as at the
    timeline's end (`PlaybackStop`), never from a view. Scrubbing, Play, Pause or any edit ends the list; the preview's own
    placements don't: the clock landing both again at the sound while it plays (drift too far, an output restart), and a
    rebuilt preview placing its playhead back (`PlayerClock.placeBack`: an optimized-media swap or a relink during a spot's
    positioned or cold start).
22. **Code shots: the moments section** ([code shots](code-shots.md); plan section 9). Every claim in it is made from the state that
    proves it, never from a record's word or a look-up that failed (Codex CXSHOTS5, 2026-12-19). The snapshot carries each code
    shot's piece (its moments, and its page's hit, at their timeline times through `MotionMomentTimes`, shown or not; its movie key,
    rendering environment and method; what its movie's receipt proves of a part render: contract 5), every tied item with the second of
    it that is tied, where that sits and what moves with it (the linkage's own rules 11 and 14), the clips no track holds (a muted
    sound, one on a hidden lane: the engine's list is of what plays), every heard voice (the linkage's own rule) and the Linkage switch
    the read froze. `moments` is in the JSON only when something in it is there, so a receipt of a project without code shots, or one
    the round didn't touch, is byte for byte what it was (`GoldenReceiptChecks`: block 1's own bytes), with one difference meant: another
    file put in a clip beside a transition is that clip's own change (`changed`), no longer its neighbour's (`changed_by_neighbour`,
    contract 5).
    - **Which moment is which** (`EditMomentGroups`): a shot's pieces compare together, before and after alike, when they are the same
      clip or continue each other (the same track, page and speed, the page's 0 s at the same second, seconds that touch; on one side
      also two halves of which one was rendered again with another page). A moment still missing on one side is the same page's moment
      of that name elsewhere when its piece went there: cut and pasted, or a split's other half moved away from the first (a freeze, a
      clip inserted there), or an undo of either; a copy beside the piece it was made from is a new one. So none of these makes a
      moment new, gone or trimmed out, and a tie to it is the same tie.
    - Moments: `moved` (from, to: within its shot, measured from the page's 0 s, and on the film, by more than half a frame of the
      project's grid each: a shot carried whole moves none, nor does one that starts as much earlier as its page has the moment later,
      as `hit_at` places it), `new`, `gone` (its page no longer has it, or the shot that showed it is deleted; the piece that showed it, or
      that has its page second now, says so, though the shot's other piece still declares it out of sight), `not_shown` (trimmed out: where
      it would be). Unknown is never "none": nothing is new after a movie that knows no moments, nor gone into one.
    - `drawn_again` (contract 3; why: another_method or another_system when both records say so, else other) and `stepped_down` (a movie
      new to the film, drawn with a simpler method than its page asks for: needs a look); `part_renders` (contract 5).
    - `ties` (`EditMomentTies`): each tie `made`, `removed` or `changed` (another moment or shot, with `was_shot` and `was_moment`;
      another second of the item; another offset) on material that was there before, whether or not anything moved: set_motion `ties`
      alone is a change, on a piece the same round split off too. The item named is the one that holds the tied second now
      (`EditMomentLineage`: the item, a split's other piece, the whole its undo put back, the clip it was pasted or put in again as). A
      tie that went on with another piece (a split of the shot, of the clip or line, or an undo of one), or on the clip put in again with
      it, is the same tie; another item tied in its place isn't, and what stands for nothing that was there brings its tie with it.
    - **Which copy is which** (`EditPlaybackMatch`): copies of one file are alike, so each clip that stopped playing a second is
      matched with one that started to, each once, what says most first: the same tie, at whatever second, before anything else at
      any; a tie to the same moment, as far from its moment as it was, a tie to a moment of the same name (another shot put in its
      shot's place), where it was, a part of the same clip, then time order. A clip that is one copy's is no other's, at any second,
      unless they are parts of one clip. A clip that plays the second on both sides is itself, a copy beside the clip it was made from
      is new, and a cut moved between two parts hands over what it passes. So a list's ticks put in again on its new beats changed no
      tie, and a shot pasted with its ticks has each on its own moment.
    - `followed` (contract 5): the tied items, and the subtitle lines and translations that went along, each naming the tied item it
      went `with`; the summary counts the tied ones and says how many lines went with them. `off_moment`: tied items more than half a
      frame off their moment plus offset (`off_by`), each with `why` when it can be told (in this order: following would start it
      before 0:00, `before_start`; put its voice over another heard voice, `voice_over_voice`; its shot was drawn again in another
      rendering environment with this moment moved, `other_system`; the Linkage switch is off as the read froze it, `linkage_off`),
      else no why; one already off it by as much before the round (the piece a split handed the tie to as well) is not said again, one
      that was on it is, however little it moved off.
    - `near_moment` (report only): what sat on a moment shown before and after, and isn't on it now, each side judged on its own by half
      a frame: untied items by their start, formerly tied ones by their tied second and offset, wherever that second is now, V1 cuts
      (the same cut after one of its clips was split); `gone`: what was tied is nowhere on the timeline any more (asked of
      `EditMomentLineage` and nowhere else: a tied item deleted, a line merged into another; a picture dragged to V1, a clip cut and
      pasted or muted is still there). What is tied now, or moves with something tied, is its tie's to judge.
    - What two states can't tell: a tied effect deleted and the same file added somewhere else for another purpose reads as that effect
      moved and untied (the runs read it as a move too); two copies of a page with different movies that change places both read
      `drawn_again`, though neither was.
    - The page's `hit` (never in a page's list) counts as a moment for ties, `followed`, `off_moment` and `near_moment`, and is in none
      of the lists of moments.
    - One of part 2's leftovers shows here: merged tied lines read `near_moment` / `gone`. (An add_clips `follow` whose moment moved so near
      0:00 meanwhile lands at 0:00 with its head trimmed, its hit on the moment, so nothing is off it.)
    - Kinds: `.moment`, `.drawnAgain`, `.tie` plain; `.offMoment` (its why optional), `.nearMoment`, `.steppedDown` need a look.
    - Cost: nothing without code shots or ties; a page is named (its record in canonical form, hashed) once for each timeline a receipt
      looks at, and a fix tried compares no moments when nothing is tied; else linear in shots, ties and items, with sorting by page, a binary search per moment, and
      for a moment missing in its placement those of its page and name elsewhere, for a tied second its item lost the clips of that file
      (200 shots × 24 moments, 500 ties, 2,000 items in well under the 0.5 s `SrtFlowSharedChecks` allows, also with every shot pasted
      elsewhere, or with the 500 copies of one effect all put in again).

## 4. Tolerances

| What | Tolerance | From |
| --- | --- | --- |
| Source ranges, anchors and offsets | 0.0005 s | `TimelineLinkage.epsilon` |
| Seams and gaps | each pipeline's own 10 ms rule: V1's picture the export's `>`, V1's sound the engine's `<`; other tracks touching only | `TimelineState.mainGapTolerance` |
| A replacement covering its picture | 0.05 s | `VoiceChangeLanding.slack` |
| Click hint | −45 dBFS in the 5 ms next to a hard edge, from the source's finest waveform peaks (64-sample buckets) | `EditTolerances` |
| Spots | 1 s before and after, merged; at most 12, the rest counted | `EditTolerances` |
| Cut suggestions | frames through `FrameGrid`, as the judge gives them | the cut judge |
| A fix moving a cut | within the judge's reach, 0.3 s of media | `AISpeechCuts.maxShift` (`EditTolerances.fixReach`) |
| A click fix's fade | 10 ms, shortened by the audio-fade clamp on a short clip; none below 2 ms | `EditTolerances.clickFade`, `FadeWindow.clamped` |
| A hand edit's burst | closed after 1 s of rest with no gesture open | `HandsOffRecorder.quiet` |

## 5. What it may claim

- **Unchanged** only for runs matched in order, or out of order because they followed a code shot's moment, whose pairs did not drift
  and whose shift is explained.
- **Clean** for a cut only inside a measured pause on every side, not beside one; the file's own edge is not (the judge
  calls a cut within one frame of it the edge, so a word there is checked by its times). `SrtFlowSharedChecks` reads the
  JSON for every pair of verdicts and fails if `clean` appears without `in_pause` on every side; `check-edit-receipt` cuts
  36 ms into a word just after a pause and expects speech, not a pause.
- **Unverified** wherever an input is missing or ambiguous: no trusted words, levels not ready, an unclear pair, an identity
  not proven. The summary line names them; the default is never "clean".
- Click hints are hints, with their levels, never proof.

## 6. The word index

Stored next to the project (`<folder>/SkyCut/Words/<content hash>.json`), described in
[the project file](video-edit-project-file.md) "The word index travels with the project". The old per-Mac transcript cache is
not trusted by the receipt (it is keyed by path, size and length and can't prove the file is the same one). Missing coverage
is transcribed by the receipt's own job on macOS 26 (`EditReceiptTranscription`; checks turn it off with
`SRTFLOW_RECEIPT_TRANSCRIBE=0`): the harvester runs trusted (`TranscriptWindowPlan`: no cached range counts, only what was
recognized now comes back, the cache is still saved as always), and the words are stored under the frozen file's hash only
if that file is still the one read. Every harvested window of any run goes to the index alone, never the cached ranges
around it, for the projects that used the file when it was read and under the hash of the file as it was read
(`ProjectWordIndexing.Destination`). Each covered range keeps the time it was recognized (`coveredAt`, `ProjectWordRanges`,
stored exactly: Date's own seconds since 2001): fresh recognition replaces only what no newer recognition covers, so a write
landing late never erases newer words. Where two recognized stretches meet, each recognizer hears part of the word across the
seam: the same word named on both sides (its letters and digits, within 0.05 s: `ProjectWordFile.seamSlack`) is kept once, the
one already there (a real repeat that close to a seam is merged too). A window reserves a write in its folders before it is
read; once Save As moved the project, the old folder's files follow when its reservations settle, whatever was on its way at
the switch, merged by recognition time: newer wins, the new folder's own words stay when newer or recognized at the same time
(`ProjectWordIndexing.followPending`). On macOS 15–25 the receipt says words need macOS 26 and
judges cuts by sound only, but a carried index is used.

## 7. Checks

- `SrtFlowSharedChecks`: the pure rules, and a two-hour timeline (2,000 segments, 20,000 words, 200 cut sides) within 1 s;
  every reason's kind, its English (the AI's JSON unchanged, no kind in it) and the counts (`KindChecks`); each kind's group
  against the counts, the lead reason, the rows' order and where a click lands, a word cut past the twelfth spot leading the
  rows and two alike replaced sounds apart, the JSON byte for byte, watching every spot (`RowChecks`); the dry run's words on
  a linked sound (an ambience or music role too), drift (a pair already out of step too), another seam and a shaped edge, and
  an unproven identity meeting a range (`FixChecks`, `HandsOffChecks`); a pair known in step put back, left, moved further and
  cut after the drift read, a file replaced under its clip, the direction observed (`PairChecks`); an effect left behind its
  moved shot, and one carried along where its shot changed (`MoveChecks`); a code shot's moments section (`ReceiptMomentChecks`:
  moved, new, gone, trimmed out, a split that changes nothing, drawn again never unchanged, a simpler drawing, a part render
  narrowed only on the clip's own movie, tied items followed and explained, off their moment with each why and not twice, near
  moments with a V1 cut and a merged line, no section without code shots, the counts and rows, its cost); what it may claim
  (`ReceiptMomentProofChecks`: ties made, removed, changed and handed on by a split, splits undone, pasted and copied shots, a new clip
  with another movie of the page, followed only by what moved, gone only what is nowhere, half a frame on each side, a cut whose clip
  was split, the page's hit, a muted sound) and what a round's cuts, pastes and undos do to it (`ReceiptMomentLineageChecks`: a tie on a
  piece split off, tied material pasted, put back or untied, a tie handed on with its history, copies of one file told apart by each thing
  that says which is which, a moment kept at its time on the film, a part render beside a dissolve and past its own edges;
  `ReceiptMomentRoundsChecks`: 480 random rounds on a film whose truth is known) and beside the rest of the receipt
  (`ReceiptMomentRunChecks`: followers that cross, alike or not, beside one that stays, one really moved and one deleted, and that land
  on another track; a moment taken out of half a shot; what is tied counted apart from what went along); receipts without code
  shots byte for byte as block 1 made them, but for the one difference meant (`GoldenReceiptChecks`).
- `scripts/check-edit-receipt.sh`: the adapters on real timelines and media, hashes, the word store and Save As carry, the
  baseline and `get_timeline changes=true` / `since` through the real router; hands-off ranges from real commits, saved and
  reopened, each undoable step kept (a click fade at an edge ⌘Z restored is held), Save As and a save while a trim lands
  carrying the settled ranges, a slow diff ending a save at its deadline, a Save As whose document was discarded and replaced
  while it waited writing nothing; the fixes through the real router (full access, request approval, a stale revision, a hand
  cut held, the banner); every fix kind applied, then read: nothing offered back, the spot reading as fixed (`FixBackChecks`: a
  resync, a read since the version before the fixes, the slide undone instead, a since read's resync with no baseline, the
  popover's read since a round begun at the drift, a click fade; each needs the receipt's arrays; the cut into a pause in
  `FixChecks`); a request whose language couldn't be told asked once, another request inside it and a batch with a new
  stretch asked again (`RetryChecks`); the cut judge's
  subtitle evidence for 2,000 clips within 0.25 s (`AdapterChecks`); a word once at a seam (`WordStoreChecks`);
  the popover's read (`PopoverChecks`: since the round's start, no AI call, the baseline left alone, two readers' fixes, when
  the store reads, a read cancelled when the popover closes, "Fix these" and the read after it, a click whose shown list was
  replaced, a late read of an older document, a new round, another document opened into the window (a read still waiting
  then reads nothing), a Save As during the round (the receipt still lists the change, get_status names the start saved in
  the new folder), a file moved behind a symbolic link (no start named, no receipt, until a save follows it and carries it);
  the rows: four, problems first, each at its own time, a click a second before it, for spots and held fixes, a problem past
  the listed spots, each spot counted once); a popover read while it transcribes (`PopoverReadChecks`, a held stand-in
  recognizer: the timeline changed during an open read, the popover closed during one); SkyCut's time per round through the
  router (`RoundTimeChecks`: overlaps once, a queued wait apart, a job landing later and one tried again (its attempts), the idle
  tail, a call after the round and its job (`listen mix=true`), a new round at zero beside a read that got its turn before it,
  the open project opened again keeping its round, finished or working, a fresh open showing none, another file opened into
  the window mid-round by open_project or by the person: an export before its first edit counts for no round, and the round
  starts at that edit, so a change the person made before it is what the receipt compares with); code shots on real records
  (`ShotChecks`: the adapter's snapshot, a re-render settled by `TimelineSettlement` with Linkage on (followed, explained) and
  off (off_moment, linkage_off, through the analysis with the frozen switch), drawn again on another system, a part render's kept
  frames through the analysis with real receipts (a recovery, an unproven join, a movie replaced on either side: the whole shot),
  add_clips follow near 0:00 and merged tied lines reported, no moments section without code shots; `ShotTieChecks`: ties made alone
  through `AIMotionTies`, on a muted clip too, the page's hit, the timeline's own splits and their undo, a tied picture put on V1, what
  moves with a tied line or narration named once).
- `scripts/check-player-clock.sh` (`LandingChecks`): a stop before the end reached from the tick on a real player, the next
  start positioned, kept by a landing at the sound and by a rebuild during a positioned or cold start, dropped by Pause, a seek
  and an edit.
- `scripts/check-project-versions.sh`: who made each change and the round's refusals (B139), the person's typing settled as
  theirs before a save, a round undo or going back, as its own undo step (`runTypingChecks`), a draft typed over a change
  committing at once after a round undo or going back that puts its text back (an undo and the autosave then drop nothing,
  undo and redo in order: a subtitle and a marker note), else kept and refused with words that never say to finish typing
  (three languages), its field never resigned (`TypingOverChecks`); Undo This Round at the round's start leaving no empty
  undo step; `scripts/check-project-saves.sh`: a named project's diff holds Quit, an untitled one's
  doesn't (`CloseQuitChecks`); `scripts/check-project-file.sh`: format 42 (a key without ranges is damaged).
- `scripts/check-e2e.sh` (`scripts/gui-smoke/e2e/edit_receipt.py`): seeded defects through the real MCP helper;
  `scripts/gui-smoke/e2e/code_shots.py`: a tie removed and made again where nothing moves, a part render's receipt narrowed to its
  seconds, a re-render's moved moment with its tied effect followed and explained, and the same for the undo that takes both back.
- `checks/shared-module-imports.sh`.

## 8. Manual regression list (before a release)

- [ ] On a real talking-head take (10 minutes or more), delete a sentence with the AI and read `get_timeline changes=true`:
      its words, the true verdicts for the two cuts, unchanged for the rest; time a warm and a cold read.
- [ ] On macOS 15–25 without a carried index: sound-only verdicts and the note that words need macOS 26; with an index
      copied from a macOS 26 Mac, its words are used.
- [ ] A voice change on a talking shot: `replaced_sound` says needs_look for that span.
- [ ] A click hint on a real hard cut: check by ear that the line (−45 dBFS within 5 ms) is neither noisy nor deaf; note the
      levels for tuning.
- [ ] With a speech model (macOS 26): replace a take at the same path with a re-export of the same size and length, then
      read the changes: the words come from new recognition (trusted), not from the old per-Mac cache.
- [ ] Start a read that transcribes, then `cancel_job` it: the transcription stops and the slot frees (a `transcribe` right
      after runs); nothing else that was transcribing is cancelled.
- [ ] While `generate_subtitles` runs, read the changes of a project with words missing: the note says to read again, and
      the next read after it finished compares the same change, now with words.
- [ ] By hand in the editor (a real drag): during an AI round trim a clip, let the AI edit again, then open the banner's
      popover: it says the round can't be undone as a whole; ⌘Z still steps back.
- [ ] After an AI round, type a number in the inspector (no Return) and let the AI call save_project: the number lands as
      yours, and undo round=true then refuses (the checks use a stand-in for the field's synchronous commit).
- [ ] Start typing in a subtitle cell, let the AI change that cue, then press the banner's Undo This Round without leaving
      the cell: the cue goes back and your text lands at once (⌘Z takes it back, ⌘⇧Z returns it), the cell still open. Had
      the AI changed that cue before you began too, the banner says to copy your text before leaving the cell instead
      (English, 简体中文, Español).
- [ ] By hand, cut inside a word, then let the AI read the changes: the fix is held ("by hand"); apply_fixes applies nothing and
      the cut stays. Quit and reopen: the next read still holds it (format 42).
- [ ] On a real take, a round that cut inside a word: apply the ready fix, listen at the cut (the word whole, no click), then
      one ⌘Z; in request approval the AI asks first.
- [ ] After a round, open the AI banner's popover: "Checking this round's changes…" then the counts and spots; click a spot
      (the playhead goes there, paused); "Fix these" (fixed and held say why, then it reads again); "Watch only these spots":
      each spot plays from a second before to a second after, picture and sound together at every start, and Space, a click
      on the timeline or an edit ends it. Close and reopen the popover: no new read while nothing changed. In 简体中文 and
      Español no English reason shows. On a long take without words, close the popover while it checks: Generate subtitles
      is free at once (no progress, no Stop of the popover's).
- [ ] On a real code shot with a tied effect and a tied narration line (Linkage on), let the AI re-render it so a moment
      moves, then open the popover: the moved moment shows and nothing is off its moment; turn Linkage off, re-render again: the
      rows say "Not on moment …: Linkage was off" (English, 简体中文, Español), and a range render's spot covers only its
      seconds.
