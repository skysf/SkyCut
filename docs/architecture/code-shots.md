# Code shots: moments, ties, part renders and the method ladder

> Covers: a code shot, a web-motion clip whose page names its moments or its drawing methods. The moments a page declares and how
> SkyCut reads, stores and places them; ties (what follows a moment, linkage rule 14) and the bookkeeping every change runs;
> drawing part of a shot over its kept movie; a movie and its receipt as a pair; the helper's secure origin and the
> WebGPU → WebGL2 → 2D ladder; what the edit receipt and the person see; the checks, the manual list and the known limits.
> Built 2026-12-19 from the [code-shots plan](../plans/2026-12-18-code-shots.md) (the user's decisions: its section 2). Where the
> plan and the code differ, this doc says what the code does and quotes the plan.
> Not covered: the renderer's other rules ([web-motion renderer](web-motion-renderer.md)), linkage rules 1–13
> ([linkage](timeline-linkage.md)), the receipt's contracts ([the edit receipt](edit-receipt.md)), the format gate
> ([project file](video-edit-project-file.md) v43), the AI's parameters in full ([AI interface](ai-control-mcp.md) item 72).

## 1. In short

- **Moments**: a page names its key moments in `window.motion.moments`; the helper reads them at load and snaps each to a frame;
  the clip keeps them as render facts.
- **Ties**: the AI ties an item to a moment (`add_clips` `follow`, `set_motion` `ties`). Linkage rule 14 moves the item with its
  moment in the same undo step, while Linkage is on.
- **Part renders**: `set_motion` `range=[from, to]` draws only those frames with the new page, checks the seams and copies every
  other sample of the shot's movie byte for byte, or refuses. A call without `range` draws the whole shot and drops the parts.
- **The ladder**: a page names its methods (`webgpu webgl2 2d`). SkyCut picks the best this Mac draws with, steps down by itself
  when a method fails here, and says so. WebGPU loads only at a secure origin proven under the production lock.
- Ties and part renders are the AI's only in this block (user, 2026-12-18); the person sees marks and inspector lines (section 7).
  Code shots never cost credits.

## 2. Moments

### The page contract (`MotionMoments`, SrtFlowShared)

1. `window.motion.moments` is an object `{name: seconds}`, or a function returning one. It may use only `MOTION_PARAMS` and
   `MOTION_RENDER`'s size, fps and duration, never `MOTION_RENDER.method`: a step-down must not move a moment (section 5, item 13).
2. Names: a lowercase letter, then up to 31 lowercase letters, digits or underscores; at most 24 moments; each second finite and
   0 ≤ t ≤ the last frame's time. `hit` is SkyCut's: a page that declares it is refused.
3. The clip's own hit counts as a moment named `hit` when it is above 0 and the movie's moments are known, at its raw second (as
   placement uses it), for ties and for what the receipt says of them: set_motion's answer, get_timeline and the receipt's lists of
   moments name only the page's own.
4. `frame(t)` draws any frame without having drawn the ones before: frames come out of order, and a part render draws single ones.

### How the helper reads them

5. The clock reads the declaration after fonts and `motion.ready`, at render time 0, in every page instance, through a JSON round
   trip (`PageClock`). A promise or a throw is reported, never swallowed.
6. Each second snaps to the first frame the render draws at or after it, on the render's own grid
   (`WebMotionRequest.firstFrame(atOrAfter:)`, rounding as `FrameGrid` does: within a millionth of a frame counts as on it). The
   stored time is that frame's time.
7. Agreement: page instances that declare different moments fail `same_twice`, naming both values. A step-down attempt whose
   moments land on other frames than the attempt before is refused. No new check name: the six checks stay the page contract.
8. Malformed (not an object of numbers, too many, a bad name, `hit`, out of bounds): in a render the AI asked for in that call
   (`set_motion`, the request's `strictMoments`) it fails `frame_entry` with the reason. Everywhere else (the person's Re-render, a
   preset drop, recovery, Render Again) it reads as no moments, with a warning: a page from before moments may use the name.
9. A moment whose frame draws the same picture as the frame before is a warning ("The picture doesn't change at 'land'"), never a
   failure (`moment_warnings`).

### Stored and placed

10. The clip keeps them as render facts in `provenance.moments` (name, frame, time; format 43). They are outputs, not inputs: not
    in the movie's key, and `sameEdit` ignores them. A cache hit returns the receipt's moments.
11. Unknown is not none: a movie rendered before moments has `nil` (unknown) until it is rendered again; a page that declares none
    has `[]`. Nothing renders again because of this by itself: an explicit whole render does it once (section 4, item 16). Until then
    even its `hit` is unknown to following and to the receipt (section 11).
12. A moment's timeline time comes from the piece's own mapping, `timelineStart + (second − sourceStart) / speed`
    (`MotionMomentTimes`, `TimelineLinkage.Piece`), also for a moment the piece doesn't show (trimmed out). A piece shows it when
    `sourceStart ≤ second < sourceStart + sourceDuration`, both ends moved down by the linkage epsilon (half-open: a split exactly
    at a moment gives it to the right piece). That covers trims, speed and splits; a freeze's hold is a still, and the piece after
    it keeps the record, shifted. Transitions never move a clip's frames ([transition handles](transition-handles.md)).

## 3. Ties (linkage rule 14)

### What can be tied (`AIMotionTies.tieable`, `TimelineMomentFollow`)

| Item | Tied? |
| --- | --- |
| A clip off V1 in no link group: an effect, music, narration, a picture on V2 or higher | yes |
| A text or a shape outside a motion-preset group; a filter | yes |
| A typed or imported original subtitle line (no provenance) | yes; a translation made from it moves with it when every line it was made from is tied and moves by the same shift, else stays; it is never deleted or shortened while a tied line it was made from stays |
| An original line made from a sound (narration off V1, V1's own speech) | no: it follows its sound (rules 11 and 12) |
| A translation | no: it goes with the lines it was made from |
| A V1 clip or cut | no: moving V1 re-times the film; the receipt reports a cut that sat on a moment |
| A clip in a link group (a picture with its own sound, that sound, detached audio) | no: rule 13 keeps the pair together |
| A code shot; a motion-preset group member | no: shots lead; preset groups come later (plan section 17) |

### Making a tie: explicitly, by the AI

1. `add_clips` `follow: "<shot id>.<moment>"` (one per item) lands the item's hit on the moment (a sound effect's peak, a library
   effect's, or the `hit` asked for), else its start, and ties it there: anchor, the source second meant to land on the moment;
   offset 0. Refused: beside `start`, `hit_at`, `insert=true` (inserting on V1 can move the shot) or `sound=separate`, or an image
   with `hit` (`follow_with_other`); an id that isn't a code shot's (`not_a_shot`); a picture not bound for a video track above V1
   (`not_tieable`); a moment the shot doesn't have or doesn't show (item 4's codes). The plan named only `start` and `hit_at`.
2. The moment's time is read when the call is read and again right before the commit, after the item's awaits: one that is gone or no
   longer shown by then refuses the call, nothing added (`AIClipFollow.revalidate`); when it moved meanwhile, the landing is worked out
   again from the `source_in` asked (`AIClipFollow.land`, `hit_at`'s rule): near 0:00 the item starts there with its head trimmed, its
   hit on the moment. A video track that is hidden, or gone by then, is a new one on top instead (the drop rule would fall back to V1).
   Refused, nothing added: too little of the item left (`moment_too_early`); the second meant for the moment outside what plays of the
   file (`hit_outside`), or more than a day into it (`too_far`); or, tried on a copy and settled, the tie wouldn't hold
   (`not_tieable`).
3. `set_motion clip_id=<shot>` `ties: ["<item id>:<moment>", "<item id>:"]` (1–200 entries) ties items where they are; an empty
   moment unties. It goes alone (no render field beside it) and is a plain edit: one `perform` in one undo step, `changed` read from
   the state, the round noted as for any edit. Anchor: the item's own second at the moment's time when the moment lies inside the
   item (half-open), else its start; offset: the anchor's time minus the moment's.
4. Refused with one reason code and a `next_step`, nothing changed: `not_tieable` (the table says no), `tied_elsewhere` (tied to
   another shot: untie it first), `moment_unknown`, `moment_not_shown`, `too_far` (more than a day from the moment: the project
   wouldn't read such a tie back); for `ties` itself `ties_with_other`, `ties_invalid`, `unknown_item`, `not_a_shot`.
5. Nothing else ties: not the person (in this block), not the receipt's fixes, not sync_voiceover, never a call's context.

### Stored

6. `MomentTie {shot, moment, anchor, offset}` lives in SrtFlowCore beside `CueMeta`, on `EditClip`, `TextOverlay`,
   `ShapeAnnotation`, `FilterClip` and an original line's `CueMeta` (a typed line gets the meta it lacked). Anchor: a clip's
   source second, else seconds from the item's start. Behind one reference where it is kept (`Boxed`, as the clip's record is: few items
   have one, and every copy of an item pays for its fields). Written only when present; format 43 (an older writer would drop it).
   Read leniently: a tie that doesn't read, or whose anchor or offset lies beyond a day (`MomentTie.bound`, the bound a tie is made
   within too), is no tie and the item opens where it is.
7. Copies carry no tie: paste and `duplicate_items` (both through `TimelineClipboardPayload`) drop it, and a pasted line's meta
   isn't copied. A split gives a tied clip's tie, or a tied line's, to the piece that holds its anchor, half-open: a split exactly
   at the anchor gives it to the right piece (`TimelineClipSplit`, `SubtitleTrackEditing`).

### The order in every change (`TimelineSettlement.settle` and `settleLive`)

8. The magnet, as before (`MainMagnet`).
9. **Bookkeeping, whatever the Linkage switch** (`TimelineMomentFollow.keepUp`), before any linkage rule moves anything:
   - re-pointing at splits: a tie whose shot was split names the piece cut from it that shows its moment now; an original line made
     from a clip that was split names the piece its words are in (the split's `cutFrom` lineage exists only in this change);
   - a tie goes when its item can't be tied any more (the table; whatever its age), its shot or moment is gone (a shot whose moments
     are unknown keeps it; an ordinary file that replaced the shot under the same clip doesn't), its anchor left the item, the clip's
     media was swapped (`edit_clip file`, an upscale), or the change moved the anchor off its moment (a deliberate remap; moving the
     item together with its shot keeps it);
   - any other change keeps it (volume, a tail trim, fades, a look), also while the item is off its moment;
   - a tie the bookkeeping changed is not a touch for linkage's rule 5 (`aligningTies`).
10. **Linkage, only with the switch on** (`TimelineLinkage.follow`, rule 7's one place):
    - ownership: every tied item, and a translation whose originals are all tied to one moment, is its moment's (`owned`). V1's rules
      skip them and a V1 drag doesn't carry them (`attachments`);
    - V1's rules as before. A code shot on V1 moves with V1 like any picture, and what is tied to it follows its moment;
    - **rule 14** (`TimelineMomentFollow.move`, its rules on plain values in `MomentTies.plan`): each tied item this change didn't
      touch moves by its moment's shift (the moment's time after the change minus before), keeping its offset. A piece a split made
      shows its moments where its origin did, so a split moves nothing;
    - a move that would put the item (or a tied line's translation) before 0:00, or a tied voice over another heard voice on any track
      once every move is made, isn't made: the item stays and is reported (`before_start`, `voice_over_voice`; a moment known on one
      side only: `moment_unknown`). A voice that stays takes its place back, so the voices are checked again until nothing more stays.
      Nothing is trimmed;
    - a heard voice: a saved role says whether a clip is one; without a role, one that original lines were made from (narration, an
      interview, a presenter on V1) or that SkyCut made as narration (its own voice-over folders, as the delivery checks infer it:
      `AIListenVoiceCheck.installMomentVoices`, never the audio library, so nothing is fetched). With sound, not muted, silent or
      hidden, on a lane that isn't hidden;
    - one landing pass for every move, V1's and the moments' (`TimelineLinkageLanding`: clips change track, texts rows, filters
      layers; shapes and lines may overlap);
    - rule 11 then moves the lines of a tied narration that moved. A tied line moves whole, and a translation moves whole with the
      lines it was made from by their one shift; lines that share a translation move together or stay together (rule 12's two-end
      retiming is V1's).
11. Reframe and colours, as before. `settleLive` (drags, trims, sliders, replayed from their snapshot) runs 8–10 without the
    reframe and never deletes.
12. The same undo step as the change. Undo, redo, Undo This Round and restores put states back verbatim (no settling).
13. Switch off: nothing follows, and the bookkeeping still runs (a split still re-points). Turned on again, nothing moves back: an
    item left off its moment stays there, reported by the receipt, until it is tied again.
14. Results that report linkage add `followed` and `not_followed: [{id, why}]`, read from the final placement (`AILinkageReport`).
    `moved` counts rule 14's moves too; the note that V1's clips moved things appears only when V1's rules moved something.
15. Cost. Every change of every project pays three looks through its clips where they lie (`ClipScan`: was anything cut, is anything tied
    after it, was anything before; a fourth once a clip was split in this run of the app) and nothing else; the answer is handed on to
    linkage, never asked again. With ties, a few more such looks, and copies of the tied items and the shots they name (of the code shots,
    when one was cut or drawn again with new moments); the timeline's clips are never all copied for it (`ShotCostChecks` counts looks and
    lists; [the case](../bugfixes/2026-12-19-code-shots-slowed-every-round.md)). In a release build (M1, 196 clips, 33 code shots) V1 moved
    under 30 items takes 2.0 ms, 2.3 with the 30 tied; a dragged shot landing with its 30 items 0.6 ms by hand and 0.9 following; each less
    than before block 2. The checks' unoptimised build plans 2,000 items with 500 ties and 200 shots within 1 s, the median of three, and
    120 drag steps over 400 generated lines within 0.75 s.

### Subtitles

16. Lines made from a sound follow it, as before: a narration's (rule 11), V1's own speech (rule 12); they can't be tied. A tied
    narration takes its lines along (rule 11 runs after rule 14). A split re-points the right piece's lines (item 9), so they keep
    their owner through later edits: the linkage doc's old known limit is gone.
17. A typed or imported line follows V1's picture as before unless it is tied; tied, it moves whole with the moment, and so does a
    translation whose every line is tied to that one moment.

### Paths that commit without settling

18. **sync_voiceover** runs the bookkeeping and, with Linkage on, rule 14 alone on its plan (`TimelineLinkage.followMoments`: V1's
    rules stay out of a mapped plan), before its final validation, so what is checked is what lands. It reports
    `linkage.followed` / `not_followed`, and `linkage_reapplied: true` only when something followed. Its own mapping still isn't
    re-linked ([voiceover sync](voiceover-timeline-sync.md)).
19. **The receipt's fixes** run a dry run that settles a copy exactly as `perform` does (bookkeeping and rule 14 included,
    `EditFixDryRun`) and apply that state; they tie nothing ([the edit receipt](edit-receipt.md), contracts 15–17).
20. **Recovery and Render Again move nothing**: they write the movie and its render facts as a document repair (no settling, no undo
    step). A movie recovered on another system with other moments keeps them; what is tied to them stays where it is, and the
    receipt reports it off its moment (`other_system`).
21. Why following is part of the change and not one of the receipt's fixes: following a moment is linkage's following the picture
    (one intent, one undo step), and the person's own changes (dragging a shot, the inspector's Re-render) have no round to fix in
    (plan 6.7). A tie is the AI's stated intent; a hand remap unties it.

## 4. Drawing part of a shot

### The request, checked before anything is queued (`AIMotionRequest`, `WebMotionPartRender.plan`)

1. `set_motion clip_id=<shot> range=[from, to]` (page seconds, like `hit`) with a changed `page`, `template`, `parameters` or
   `fonts`. Refused at once, each with its reason and next step: a range that isn't two finite numbers with 0 ≤ from < to, every
   entry a number (`range_invalid`); `at`, `hit_at`, `hit`, `duration`, `format`, `track`, `ties` or `restore` beside it
   (`range_with_other`); no `clip_id`, or nothing that changes (`range_needs_change`); a clip that isn't a code shot (`not_a_shot`).
   `range[]` is one of set_motion's time paths in the router (finite, within a day).
2. Then, before rendering, with one reason code each, `changed: false` and a next step that works (the whole shot, the same call
   without `range`, unless noted): `clean_up_running` (the same call when it is done); `not_rendered` (no movie yet); `timing_differs` (the merged record changes the length,
   hit, size, frame rate or forced format); `method_differs` (the new page doesn't name the method the kept frames were drawn with,
   or names methods where the old page named none); `recipe_unreadable` (looked at before the movie: whatever would bring that back
   draws it from the recipe); `receipt_unbound`, `movie_missing`, `movie_cleaned` (item 3); `method_unavailable` (the recorded
   method can't draw here now); `key_changed` (the movie's key isn't what its record renders on this Mac today with its recorded
   method: another system, fonts or method); `range_outside`, `range_empty` (a range inside the shot); `range_whole` (every frame: a
   whole render); `past_caps`; and while it draws, `base_changed` (the same call again). An end past the shot's is drawn to the shot's end: the answer's `range`
   gives the page seconds asked for and the ones drawn (`requested`, `applied`).
3. A movie that can't be drawn over: `receipt_unbound` (there, but its receipt is from before code shots, binding no movie bytes and
   knowing no moments, or is gone) and `movie_missing`: the call in the next step draws the shot once as it is, under a name of its own
   when a movie is in the way (item 21; it stays for whatever shows it), then the range works. That call is set_motion with only the
   clip_id; for a shot drawn in parts its name goes beside it, so nothing changes and it is drawn again from its recipe, every part kept
   (item 16: with only the clip_id they would go). `movie_cleaned`: restore=true first (Render Again, from the recipe too).
4. So SkyCut joins only when the shot's movie is there with a bound receipt, its key is what its record renders on this Mac today
   with its recorded method, the new page draws with that method (always the shot's own, whatever record or template the call came
   with), the range fits the kept movie (no see-through frame into an opaque one: item 8), and no clean-up is under way. Caps: 8 parts, 3 earlier pages, 1 MB of earlier pages (`MotionRecipe`; the
   helper checks the same).

### What the helper does (`CompositeRun`, `MovieJoin`, `FrameDrawer`)

5. The kept movie must be the very file its bound receipt names (identity, format, alpha, frames, read back), else `base_changed`.
6. Each page that draws loads: three instances for the newest, one for each earlier page.
7. Seams: up to two kept frames on each side of each drawn run are drawn with the page that draws the run and must hash as the kept
   movie's receipt says, else `seams_differ`, naming the frame and its time (not `same_twice`, which means the page keeps state).
8. Each encode is drawn in the kept movie's format and alpha mode, its first frame fed first (marked when the movie has alpha; drawn
   as a lead-in when the movie no longer shows it). A see-through frame into a movie without alpha is `see_through`.
9. Samples are drawn again (spread over each page's drawn frames, on another instance, last first); the empty-frame rule runs over
   the whole movie, the kept frames' flags taken from the old receipt; the moments are each part's (item 15).
10. The join is passthrough (`MovieJoin`): compressed samples are copied, never decoded and encoded again, each retimed to its frame,
    under the kept movie's format description. Another description is `format_differs`, never re-encoded. HEVC motions are
    all-intra, so a join may fall on any frame.
11. Accepted only when the joined movie reads back as one movie (one description, every frame at its time); every kept sample's
    bytes equal the kept movie's sample at the same index (checked against what was drawn and kept, never against the join's own
    plan); the frames on both sides of each join decode exactly as in the movie each came from; and the kept movie is unchanged
    after it all. Else `join_failed` or `base_changed`. Nothing else is tried.

### What may be claimed (plan 7.4)

12. "Kept byte for byte" for the kept frames (`part.kept_byte_for_byte`), "seams checked at N frames" (`part.seams_checked_at`, the
    frames decoded at the joins), and what was drawn (`part.drawn`). Drawn-pixel hashes prove only what was drawn ("drawn the
    same"), never "the same movie"; never that the new page draws the kept frames the same, nor that a page is random-access.

### The recipe the clip keeps (`WebMotionClipParts`, `MotionRecipe`, `WebMotionParts`)

13. `parts`: the frame count; the encodes, each with its source and first frame; the parts in order, each naming its encode and the
    SHA-256 of its frames as drawn; the SHA-256 of the movie the last part render kept samples of; the format and alpha. `earlier`:
    the pages, parameters and fonts kept for the frames they still draw, newest first. The record's own page, parameters and fonts
    are the newest (source 0), what the AI and the inspector edit. No `parts` = drawn whole, as before.
14. Encode boundaries stay separate even where neighbouring parts share a source, so recovery reproduces every encode and its alpha
    mark. One method and one render identity for the whole movie (item 2 makes a range match them).
15. A composite's moments are each part's source moments inside that part, the kept frames' as the kept movie had them; one name
    given twice is `moment_twice`.
16. An **explicit whole render** (`set_motion` with `clip_id` and no `range`, with something that changes the drawing or with nothing
    else at all; the inspector's Re-render) draws every frame with the newest page and drops `parts` and `earlier`; the answer says so
    (`note`), or says that its newest page's movie was there and reused. It takes a movie already there only with a receipt that binds
    it, so a movie from before code shots is drawn again once, under a name of its own (item 21), and then knows its moments and can be
    a range's base. Only a call that moves or renames the shot, or changes its form's fields, reuses its movie and keeps the composite.
    The answer says `unchanged` only when the movie was taken as it was (a cache hit) and neither the clip nor its lane differs.
    `project:<clip>` reuse gives the newest page, whole.
17. A composite's key adds its parts and encodes, each earlier page's digest, the base's digest, the format and alpha: a composite
    made from another base never shares a name. A shot drawn whole keeps its key.
18. Format 43: an older writer would drop the recipe, and recovery would draw every frame with the newest page. A recipe that doesn't
    read is kept as one that can't be joined again, never read as "drawn whole". A composite on the clipboard is payload version 2:
    an older SkyCut pastes nothing rather than drop the recipe.

### A movie and its receipt, published as a pair (`WebMotionReceipts`, `WebMotionPairLock`, `WebMotionMovieBinding`)

19. A new receipt binds its movie: the whole file's SHA-256 and size, hashed in the helper's read-back, and the file's identity
    (device, inode, size, modification time) right after the rename. Receipts from before still decode.
20. A cache hit needs six distinct passed checks (six entries of one check are not six) and that very file: the identity matches,
    or else (a copy: Save As, a copied folder) the file hashes once as recorded and the receipt is written again with the copy's
    identity. A receipt from before code shots keeps the old rule (nothing renders again because of this block) and can't be a
    range's base. A hit, a pair another render published meanwhile and a pair found in a new folder are taken only when they show what
    a fresh render must (`WebMotionCache.Acceptance`, `WebMotionActions.adoptable`): the moments of the attempt before, each part of a
    composite drawn as recorded, no malformed moments read as none for a call that asked, and for an explicit whole render a bound
    receipt.
21. **Nothing is ever replaced** (Codex CXSHOTS6 R1; the checks' forced renders aside): a movie there may be shown by another clip, an undo
    step or another project in the folder. A render takes the first of its names that is free or holds a pair it may take (the same
    proofs as a fresh render; for an explicit whole render a bound receipt; for a clip that knows its moments, one that knows them too: a
    movie from before them, still under the first name after the clip's own was cleaned up, would leave its tied items behind): the name its clip has, then its key, then the key's
    variants (up to 8 in all), so a movie from before code shots, one whose receipt is gone or a file that isn't a movie keeps its
    name, and the clip's record names the new one. A render carried into a project's new folder does the same there. The new receipt
    is staged beside the place; a receipt left there without its movie is set aside (a file only; a folder under its name makes the
    name taken); the movie is renamed in only when the name is free and must then be the very file staged; last, the staged receipt is
    renamed in and the one aside deleted. When the movie can't go in, the one aside comes back, or stays under its own name and the
    error says so. A crash anywhere in between leaves no receipt there, so nothing is a hit and the next request renders again; never an
    older receipt beside a new movie. Old names nothing shows go with Clean Up and the silent clean-up, except a movie without a
    receipt, which nothing proves to be SkyCut's ([web-motion renderer](web-motion-renderer.md) section 17).
22. Every writer of a place holds its lock (`WebMotionPairLock`, one per movie path, recursive): publication, rebinding a copy,
    carrying into another folder. Within one SkyCut only (section 11).
23. Every save, Save As included, carries each movie with its receipt and checks sizes only: hashing waits for the first use,
    outside the write's deadline. Beside a movie already there, only a receipt that binds by its hash is carried; a file there that
    can't be this motion's movie (another size than the clip's own movie, with no receipt of its own there or one that names yet
    another size) refuses the save.
24. A render whose project was saved elsewhere while it rendered (a new folder, the same document generation) is carried there first
    as a pair (`WebMotionActions.inCurrentFolder`: a valid pair already there is taken with its own facts, the clip's record rebuilt
    from them, as a cache hit), or nothing is committed.

### Recovery, Render Again, clean-up, undo, crashes

25. Recovery and Render Again draw a composite encode by encode from its recipe, with its recorded method only. On the same key
    every part must digest as recorded ("drawn the same"), else the movie is left missing with the reason; on another system it is
    drawn afresh, and the record keeps how each part draws there.
26. A composite that can't be drawn again is left missing with the reason: export refuses it as any missing motion
    (`WebMotionReadiness`), Render Again says why, and a whole render that changes the shot drops the recipe.
27. Clean Up deletes a cleaned project's movies, composites included (Render Again draws them again). No range starts while the
    project's clean-up is under way; the helper checks the base's identity before copying and after the join, and the commit checks
    that the clip still shows that very movie.
28. One undo step (`WebMotionActions`' commit). A range stays in its shot's slot, on V1 too, and so does a render that names no place
    and keeps the shot's length. The previous movie stays (the composite has its own key); redo brings the composite back; an unused
    one goes at close, as any unused render. A crash installs and commits nothing.
29. Captured before rendering and compared after it and at the commit: the document generation, the clip with its recipe
    (`sameEdit`), its source lane, the kept movie (the clip must still play the very file the plan kept samples of: a Save As during a
    range render copied it, so nothing is committed), the project's folder.

## 5. The secure origin and the method ladder

### The secure origin, only where it is proven (`Lockdown`, `CapabilityRun`)

1. Only an attempt with the method `webgpu`, and its calibration, loads its page at `https://motion.skycut.invalid/`
   (`loadHTMLString(_:baseURL:)`; WebGPU exists only in a secure context). Every other render keeps the locked `about:blank` load
   and byte-identical scripts: its pixels and key stay as they were, so the renderer version is not bumped (still 3).
2. Under the unchanged locks, that load also switches off, and reads back, 33 WebKit features a secure context would add: storage,
   the file system, the Cache API, cookies, broadcast and lock channels, service and shared workers, notifications and push,
   credentials and payments, clipboard and share, media devices and screen capture, location, wake locks, speech, gamepads, device
   orientation (`Lockdown.secureContextFeatures`). The GPU rules script removes the secure-context interfaces that have no switch
   (`PageClockGPU.removed`). A missing switch refuses the secure load: fail closed.
3. The calibration run (`WebMotionTask.calibrate`) proves it with two fixed pages of the helper's own, never the caller's, under the
   production lock. The legacy load: its surface, and a WebGL2 draw snapshotted. The secure load: the navigation delegate allowed
   exactly that URL, once; the page is a secure context at that origin; cookies and local storage are refused or absent; its surface
   minus the legacy page's is only the GPU and `crypto.randomUUID` (seeded by the clock), so anything a newer WebKit adds fails the
   proof by name; a device is made, and an offscreen clear copied into 2D reaches the snapshot; a second navigation is refused.
   Anything unproven: WebGPU is unavailable, with why. First proven on macOS 26.7.3 (2026-12-18).
4. The helper admits the secure origin only with a calibration that proved it on this very macOS build, WebKit and Mac, sent with the
   request; anything else is a capability failure before any page loads. After load, a `webgpu` page must be a secure context at
   that origin and every other page has `about:blank`'s opaque origin, else the render is refused.
5. `.invalid` is a reserved name, not an egress guarantee: the locks are the guarantee and none is relaxed. A lock exemption is the
   user's call alone.

### WebGPU in the page clock (`PageClockGPU`)

6. The pattern: draw on `new OffscreenCanvas(w, h).getContext('webgpu')`, await the GPU work, `transferToImageBitmap()`, `drawImage`
   into a 2D canvas, close the bitmap. The clock also awaits every GPU queue the page submitted to before load ends and before a
   frame is captured. Each page instance draws one frame at a time.
7. A `webgpu` context on a visible canvas, or on the offscreen canvas one handed over, is a page error naming the pattern: it would
   be captured a frame late.
8. A lost device, an out-of-memory error, no adapter, WebGPU or WebGL2 not there, or a lost WebGL context is a **capability
   failure** (exit 5, with its kind and why), never a page error, also after a page instance's last frame. A device the page
   destroyed itself, or a WebGL context it lost on purpose, is the page's own error. Everything else passes through.
9. The GPU rules are in the clock only for a page whose tag names the method sent; an untagged page gets none of them.

### Methods and the step-down (`MotionMethods`, `WebMotionAttempts`, `WebMotionCapabilities`)

10. A page names its methods, best first: `<meta name="skycut-methods" content="webgpu webgl2 2d">`. Comments, scripts and styles
    are skipped; a second tag, an unknown or repeated name or an empty list is malformed and refuses the render. Without the tag
    nothing changes and no method is sent.
11. SkyCut picks the method for each attempt and sends one; the page reads `MOTION_RENDER.method` (only a tagged page has it); the
    helper refuses a method the page's tag doesn't name. 2d is always there, WebGL2 when the calibration drew with it, WebGPU only
    where the secure origin and WebGPU were proven.
12. Which method: an explicit render, the best this Mac has; recovery and Render Again, the recorded one or one below it (never an
    upgrade); a part render and a composite's redraw, exactly the recorded one (a capability failure refuses it,
    `method_unavailable`). An upgrade to the intended method comes only through an explicit render.
13. A capability failure: once the helper and its WebKit processes are gone, the next method renders in a new run, under its own
    key; a failed method isn't tried again in that render; an attempt whose moments land on other frames than the attempt before
    is refused. None left: the render fails with the last failure's kind (`noMethod`).
14. The clip records `provenance.method`: `used`, `wanted`, `why`, and `kind` (that why as a kind, which the person reads in their
    language; format 43). A stepped-down movie is never claimed as the intended look. A later render that keeps the shot's method
    though its page's best is there says the recorded cause again only for the very step it was recorded for (the same method wanted
    and used); else that the shot keeps its movie's method, or which method is missing now, with no kind.
15. The capability is measured by a calibration run the first time this launch needs it (a page that names its methods renders,
    or recovery looks for its movie), one calibration at a time, and kept in memory per macOS build, WebKit and Mac for the life of
    the app. The plan said "cached"; nothing goes to disk, so each launch measures again.

### The key

16. A tagged page's movie key adds the method and, for `webgpu` and `webgl2`, the adapter's identity (vendor, architecture, device,
    description and a digest of its features and limits), known from the calibration before the render: a stepped-down movie
    never shares a file with the intended one, nor a movie drawn on another GPU. Untagged pages' keys leave these fields out, so no
    existing movie renders again.

### What the AI and the person are told

17. `get_status` `motion_rendering`: `"unknown"` until this launch's first calibration, else `{methods, webgpu_why}`. It only reads
    what is kept: no probe, no job.
18. set_motion's answer carries `method {used, wanted, why}` when the movie was drawn with another method than the page wanted.
19. The guide tells the AI to write a fallback method into every GPU page and never to name graphics methods in words the user
    sees. The person's inspector and notices show SkyCut's own capability messages as kinds in their language, never an API's
    name; a page's own error text stays verbatim.

### Determinism

20. The guide's rules for GPU pages: devices and pipelines built in `ready`; randomness only from `MOTION_PARAMS`, `t` and the
    seeded `Math.random`. The six checks stay partial evidence; for GPU pages the `gpu` group draws every frame twice (in order,
    then last first on another instance) and compares two renders, alpha included.
21. Snapshots stay 8-bit BGRA, and the limits are unchanged (4 s of script a frame; 60 s + 4 s a frame in all).

## 6. The edit receipt

The contracts are in [the edit receipt](edit-receipt.md); in short:

- `get_timeline changes=true` gains a `moments` section only when something is in it: a receipt of a project without code shots,
  or one the round didn't touch, is byte for byte what it was (but for a file swapped beside a transition: contract 22).
- A shot's pieces compare as one across splits, joins, an undo of either, halves a freeze or an insert moved apart, a piece rebuilt
  under a new id and a shot pasted elsewhere (`EditMomentGroups`). Moments `moved` (from, to; within the shot and on the film: a shot
  carried whole moves none), `new`, `gone` (also when its own piece is drawn again without it and only the shot's other half still
  declares it), `not_shown`; a movie whose moments are unknown makes none of them new or gone.
- `drawn_again`: the same page under another movie key (another method, another rendering environment, or anything else in its key),
  a new clip of the page in the old one's place included: never "unchanged". `stepped_down`: a movie new to the film, drawn with a
  simpler method than its page asks for (needs a look).
- `part_renders`: the shot's movie says in its own receipt that it kept, byte for byte, every frame it didn't draw of the movie whose
  receipt binds the very file the round began with; the piece neither moved nor otherwise changed. Only `redrawn` changed (a transition's
  share past the clip's own edges included), the run's change entry carries it and its spot covers only those seconds. Anything less (a recovery draws every frame again, whatever its
  recipe names; a movie replaced since on either side; a clip from before code shots, whose movie may have been drawn again in its place
  before the first baseline looked): the whole shot changed.
- `ties`: each tie made, removed or changed (another moment, another second of the item, another offset) on material that was there
  before, though nothing moved, also on a piece the same round split off; a split's hand-over of one, its undo and a clip put in again
  with the same tie are none. `followed`: tied items that themselves moved, by as much as their moment, and the lines and translations that
  moved as much with them, each naming the item it went `with` (explained, never an unexplained move or a retimed item, also past another
  clip just like it). `off_moment`: tied items more than half a frame off their moment plus offset (by
  `off_by`), with `why` when it can tell (`before_start`, `voice_over_voice`, `other_system`, `linkage_off`), never the same offness
  twice. `near_moment`: untied items and V1 cuts that sat on a moment shown before and after and are off it now, and what was tied and
  is nowhere on the timeline any more (`gone`; report only). Material cut, pasted, put back or put in again is followed by who plays its
  tied second now, never by a clip's id alone (`EditMomentLineage`); copies of one effect are matched one to one, what says most first
  (`EditPlaybackMatch`). The page's `hit` counts for all four, and is in no list of moments.
- Counts: moments that changed, shots drawn again and ties count as changed; `off_moment`, `near_moment` and `stepped_down` need a look.
- The logic is in SrtFlowShared (`EditMoments`, `EditMomentContext`, `EditMomentGroups`, `EditMomentShots`, `EditMomentItems`,
  `EditMomentLineage`, `EditPlaybackMatch`, `EditMomentTies`, `EditNearMoments`, `EditMomentSpots`, `EditReceiptMoments`,
  `EditFollowedRuns`, the snapshot's `EditSnapshotShots`), fed by the App's `EditSnapshotShotsAdapter` and `EditAssetKeys.motionProofs`.

## 7. What the person sees

The pictures were approved on 2026-12-19 (plan section 11; `scripts/render-code-shots.sh`).

- A code shot's block draws a tick for each moment its piece shows (named on hover by the block's own bubble: every code shot has ticks, so
  they are never hover targets, [instant tooltips](instant-tooltips.md) section 5; which moments a piece shows is SrtFlowShared's
  `MotionMomentTimes`, the receipt's rule too) and a faint line where a composite's parts meet. A tied item's block (a clip, a text,
  a shape, a filter, an original subtitle line) draws a small head at its tied second ("Tied to moment …", true with Linkage off
  too). The blocks make these from their own clip or item only; a line's row reads its tie and passes the value
  ([preview perf ratchet](preview-perf-ratchet.md)).
- A render no method its page names could draw says so as a kind ("This motion couldn’t be drawn: there wasn’t enough graphics
  memory.", "…the graphics drawing was interrupted.", "…the graphics method it needs isn’t available.": `MotionCapabilityWords`,
  from the failure's kind or `WebMotionRenderError.noMethod`), in the inspector and in recovery notices; the AI reads the
  helper's own text. A step-down records its cause as a kind (`WebMotionClipMethod.kind`), which the inspector line says; a
  movie that recorded none says "Rendered with a simpler method." and no cause. No string table, in any language, names WebGPU or
  WebGL (`scripts/check-localization-coverage.sh`).
- The web-motion inspector lists the moments, read-only (a trimmed-out one says so); "Rendered with a simpler method: …" (past
  tense, only a cause the render recorded); and "Part of this motion keeps an earlier version (…). Re-render draws the whole
  motion again."
- The AI banner's receipt rows name the new kinds.
- No new button, panel or setting; following obeys the Linkage switch; the person's words never name a rendering API
  (`CodeShotMarks`, `CodeShotNotes` and their views).

## 8. Where the logic lives

- **SrtFlowShared** (Foundation only; frame numbers and half frames come from the adapters, never `FrameGrid`): `MotionMoments`,
  `MotionMomentTimes`, `MotionRecipe`, `MotionMethods`; the receipt's `EditMoments` and its neighbours (section 6). The helper
  depends on SrtFlowShared since this block, so it validates with the App's own rules.
- **SrtFlowCore**: `MomentTie` and `MomentTies`. The plan (section 10) put `MomentTies` in SrtFlowShared; it lives beside the stored
  tie instead, because rule 14 runs inside `TimelineLinkage.follow` and 22 check scripts compile linkage without SrtFlowShared.
- **SrtFlowWebMotionKit** (App and helper): `WebMotionMoment`; `WebMotionComposite`, `WebMotionPartReport`, `WebMotionPartRefusal`;
  `WebMotionCapability`, `WebMotionCapabilityFailure`; `WebMotionMovieBinding`; the request's `method`, `strictMoments`,
  `composite`, `capability` and `task`.
- **The helper** (`skycut-web-motion`): `Lockdown` (the secure origin), `CapabilityRun`, `PageClock` (moments), `PageClockGPU`,
  `FrameDrawer`, `CompositeRun`, `MovieJoin`, `HelperRun` (the order and the admission).
- **The App**: `TimelineSettlement` (`settle`, `settleLive`), `TimelineMomentFollow`, `TimelineLinkage.follow` / `followMoments`,
  `TimelineClipSplit`, `TimelineClipboardPayload`; `AIClipFollow`, `AIMotionTies`, `AIMotionRequest`, `AIMotionReport`,
  `AILinkageReport`, `AIMotionSummary`; `WebMotionAttempts`, `WebMotionCapabilities`, `WebMotionCache`, `WebMotionParts`,
  `WebMotionPartRender`, `WebMotionReceipts`, `WebMotionPairLock`, `WebMotionProjectFiles.carry`, `WebMotionActions`,
  `WebMotionRecovery`; the record's `WebMotionClipParts`, `WebMotionEarlierPage`, `WebMotionClipMoment`, `WebMotionClipMethod`;
  `EditSnapshotShotsAdapter`; `CodeShotMarks`, `CodeShotNotes`.

## 9. Checks

| Where | Pins |
| --- | --- |
| `SrtFlowSharedChecks` | moments (names, bounds, snapping, agreement, `hit`, the no-change warning, a composite's), moment times (half-open pieces), recipes (overlays, caps, seams, encode plans, broken recipes), methods (the meta tag); the receipt's moments ([the edit receipt](edit-receipt.md)) |
| `SrtFlowCoreChecks` | `MomentTies`: anchors, upkeep, the follow plan, before 0:00, voice over voice |
| `scripts/check-web-motion.sh` `secure`, `gpu`, `methods`, `moments`, `parts` | the proof under the lock and its failures; the OffscreenCanvas pattern and the queue await; the ladder, injected failures and the macOS 15 simulation; moments at load; part renders, refusals and recovery of composites ([web-motion renderer](web-motion-renderer.md) section 13) |
| `checks/web-motion-wiring.sh` sections 4, 10, 11 | one secure origin, only for `webgpu`; the GPU rules only with a method; the queue await; pairs published and carried in order; joins only in the helper, by passthrough, proven independently of the join's plan |
| `scripts/check-motion-placement.sh` `shots`, `shots-whole`, `shots-repair`; `cache` | real App objects and helper: moments recorded, part renders with undo and redo, keeping or dropping the recipe, refusals, recovery of composites, ties through a re-render, Linkage off, a hand move, copies; `follow`, `ties` and `range` through the real tools; the ladder with WebGPU simulated away, and a recorded cause said again only for its own step; `ShotsWhole`: an explicit whole render binding a movie from before code shots and dropping a recipe, `unchanged` only for a movie taken as it was, a range in its V1 slot, a Save As during one, refusals with a reason and a next step; `ShotsRepair`: movies lost or cleaned up. `cache`: the movie–receipt pair and its races |
| `scripts/check-timeline-snap.sh` group 1n (`LinkageMoments.swift`) | rule 14 and the bookkeeping on plain states in settle's order: the scenarios in [linkage](timeline-linkage.md) |
| `checks/timeline-drag-wiring/linkage.sh` | `settle` and `settleLive`: the magnet, the bookkeeping outside the switch, then linkage; rule 14 only in `TimelineLinkage`; ownership in V1's rules and the drag |
| `scripts/check-project-file.sh` groups 56–57 (`MotionParts.swift`) | the v43 gate per field, keys only when present, round trips, older and newer files, a broken recipe or tie |
| `scripts/check-voiceover-sync.sh` (`momentsFollow`) | a mapped shot moved by sync_voiceover takes its tied item along in the same commit; the answer says so |
| `scripts/check-mcp.sh` | set_motion's fields with `range` and `ties`, the catalog within 100,000, the guide's names |
| `scripts/check-edit-receipt.sh` (`ShotChecks`, `ShotTieChecks`, `ShotCostChecks`) | the receipt's App side for code shots ([the edit receipt](edit-receipt.md) contract 22): real records, splits, ties and receipts; what they cost a round, as counted work |
| `scripts/check-motion-placement.sh` `shots` (`ShotsUI`) | the blocks' ticks, seams and tie heads from their own records, the inspector's lines, the recorded cause of a step-down, a failed render said as a kind |
| `scripts/check-localization-coverage.sh` | no string table names WebGPU or WebGL |
| `scripts/check-e2e.sh` (`code_shots.py`) | through the real MCP helper: a page with a moment, an effect with `follow`, untied and tied again (the receipt tells each, though nothing moves), a range render and its narrowed receipt, a re-render moving the moment with the effect following, one undo that brings back the moment, the movie drawn in parts with its recipe, and the effect with its tie. Every render must show the six checks by name; `checks/E2E/CodeShotsScenario.py` feeds the scenario a film with evidence missing, too little undone or ties untold, and it must fail |
| `scripts/render-code-shots.sh` (not in check-all) | the pictures, from stored records |

Counts, runner conditions and reverse verification: [check catalog](../testing/check-catalog.md).

## 10. Manual regression (before each release)

- [ ] On this Mac (macOS 26): a page that names `webgpu webgl2 2d` renders with WebGPU; get_status's `motion_rendering` lists it.
- [ ] The same page with the GPU busy enough to fail steps down: the inspector says it in plain words (en, zh-Hans, es) and
      set_motion's answer gives `method`.
- [ ] A range render of a real, heavy 3D shot: play across both seams, in the preview and in an exported film.
- [ ] A tied effect, a tied narration and its subtitles follow a re-render that moves their moment; one ⌘Z takes it all back.
- [ ] A project copied to another folder with its `SkyCut/Motion` folder, then range-rendered there.
- [ ] A clean-up, then Render Again of a composite: it comes back, drawn the same.
- The macOS 15 path stays untested on a real Mac (plan section 2, item 7).

## 11. Known limits

- **SkyCut and SkyCut Beta writing into one motion folder at the same moment** (Codex CXSHOTS3 B3, CXSHOTS7 B1; backlog): the pair
  lock is per process, so two SkyCuts publishing or carrying the same movie at once aren't kept apart. With the exclusive rename
  (item 21) neither replaces the other's movie and the second one takes the next name; on a drive without it (exFAT) one can replace
  the other's in the instant between the look and the rename. On any drive, a receipt one of them had set aside can come back over
  the other's new one, and a crash in that instant can leave a receipt from before code shots beside the other's movie.
- **Speech-duck keys** (plan 18, item 9): keys on music made by `duck_others_db` don't move when rule 14 moves narration; the receipt
  shows the moved narration, and the AI sets the duck again.
- **A same-origin `about:blank` iframe** in a `webgpu` page keeps the interfaces the GPU rules removed (the script runs in the main
  frame only), and its GPU queues aren't awaited. No network or storage is reachable from it.
- **Progress on multi-GB movies**: join, proof and hash progress is untested there.
- **A save compares movies by size only** (section 4, item 23): another file of the same size under a movie's name in the new folder is
  found by its hash at its first use, not by the save.
- **A V1 shot re-rendered with a new length or a new place** still moves up to a video track above V1, as before this block.
- **A movie from before code shots that a project shows as an ordinary file** (its `.plain` mark) stays unbound: its shot's moments stay
  unknown and no part of it can be drawn until the whole shot changes.
- **A translation made from several tied lines** stays where it is when the change that moves their moment itself touches one of them:
  a touched line doesn't follow (linkage's rule 5), so its lines don't move by one shift.
- **Merging tied lines keeps one tie**: the receipt reports the other line under `near_moment` with `gone: true`.
- **A shot rendered before moments**: its moments, `hit` included, are unknown to following until it is rendered again. A tie to its
  `hit` can be made, but nothing follows it until then.
- **macOS 15**: untested on a real Mac (none here; CI runs macOS 26). Only the simulation (`SRTFLOW_WEB_MOTION_TEST_NO_WEBGPU=1`
  in the helper, a capability without WebGPU in motion placement) and the calibration stand for it.
- **CI draws nothing with WebGPU**: GitHub's macOS runners are virtual Macs with WebGL2 and no WebGPU adapter (2026-12-19), so the
  workflow sets `SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1` for check-all. Ten checks of `gpu` and nine of `methods` draw with WebGPU: they don't
  run there, and say so. Everything else does, the secure origin's network lock and the WebGL2 step-down included. Run
  `scripts/check-web-motion.sh` and `scripts/check-motion-placement.sh` on a Mac with WebGPU before each merge that touches web motion.
