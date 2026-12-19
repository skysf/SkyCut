# 2026-12-19 Code shots made every round of edits slower, also in projects without one

Found by measuring before the merge; no build with it reached a user.

## Symptom

Block 2 ([code shots](../architecture/code-shots.md)) against the code before it, debug builds, an M1, the One Second film (196 clips, 33
code shots; matched launches, a spread of about 0.01 s):

| What | Before | With block 2 |
| --- | ---: | ---: |
| Ten plain calls, nothing tied (warm) | 1.765 s | 1.843 s |
| The same with `follow` and `ties` | – | 1.909 s |
| – the receipt (`get_timeline changes=true`), nothing tied / tied | 288 ms | 346 / 365 ms |
| – an `add_clips`, untied / with `follow` | 14 ms | 16 / 30 ms |
| One commit that moves V1 under 30 items, untied / tied | 12.3 ms | 14.7 / 22.2 ms |
| Landing a dragged shot with its 30 items, by hand / following | 5.7 ms | 7.6 / 14.1 ms |
| Scrolling a timeline with 36 code shots, a step | 28 ms | 30 ms |

## Root cause

Five, found with `sample` on the real calls; every one had looked cheap where it was written:

1. **A receipt named every shot's page twice for each timeline it looked at.** The name is the page with its parameters in canonical form,
   hashed: 0.16 ms each, 33 shots, and four timelines in a receipt with two fixes to try (before, after, and one for each fix).
2. **"Is anything tied?" was asked after the work.** Every change of every project first listed what it had cut (two lists of all clips),
   then asked the question five times, each time copying every clip.
3. **With ties, each settlement made three dictionaries of all clips** to read five of them, and `add_clips` `follow` settles its call twice: on
   a copy, to learn whether its ties hold, then for real.
4. **The values got heavier.** A clip grew from 985 to 1,177 bytes (a tie, a recipe of parts, earlier pages, moments, a method), almost
   always empty, and the timeline copies and compares its clips for everything it does: 7 to 20 % on each copy and comparison.
5. **A tick was a hover target.** Each moment's tick on a shot's block took the pointer itself to say its name, three a shot, with an AppKit
   view per shot to hang the names from. SwiftUI measures each of them again at every step of a scroll.

And what made 1 to 3 expensive was older: `TimelineState.clip(with:)` built a list of all clips, copying each, to find one (0.19 ms). One
receipt with two fixes asked 800 times: 150 of its 290 ms, before block 2 too.

Nothing caught it because block 2's checks bounded its own parts, each alone and against generous limits (0.5 s for a diff of 200 shots), and
nobody timed a round before and after until the whole block was done.

## Fix

- The shots' part of a snapshot takes each page's name from the piece that has it (`EditSnapshotShotsAdapter`), and a fix tried compares moments
  only when something is tied (`EditMomentContext.ifTied`).
- `TimelineMomentFollow.keepUp` lists pieces only when the change cut something (`TimelineLineage.cuts`) and hands its answer to "is anything
  tied?" on to linkage. With ties, it and rule 14 copy the tied items and the shots they name, never the whole timeline.
- `ClipScan` looks at clips where they lie, without copying one; `clip(with:)` and `location(of:)` use it (4 µs).
- A clip's record and every item's tie sit behind one reference each (`Boxed`): a clip is 785 bytes, lighter than before block 2. The project
  file is the same.
- Ticks are drawn and nothing else: the block's own bubble names the one under the pointer (`TooltipParts`), told by the timeline's one
  continuous hover ([instant tooltips](../architecture/instant-tooltips.md), section 5). Few items are tied, so a tie's head keeps its target;
  on a clip it hangs its name from the block's anchor instead of one of its own.
- A waveform's columns are read in place, without a list for each pixel (`WaveformPeaks.extremes`).

No rule, receipt or answer changed, and the same names show in the same places. Tried and dropped: hover targets for the ticks only while the
pointer is over their block (putting them in and taking them out lays the whole timeline out again, half as much work again for a scroll under a
resting pointer); ticks as shapes (more than one Canvas a shot); a tie's empty overlay turned into an `if` around the block (five times its cost).

## Verification

The same project and calls in one process, medians in ms (M1). "Before" is the code before block 2; two numbers are untied and tied:

| What | Debug: before | Block 2 | Now | Release: before | Now |
| --- | ---: | ---: | ---: | ---: | ---: |
| A receipt with a fix to try | 275 | 328, 352 | 153, 162 | 178 | 101, 103 |
| A receipt with nothing to fix | 94 | 111 | 80, 81 | 66 | 54, 55 |
| `add_clips`, an effect; with `follow` | 10.6 | 11.9, 24.8 | 9.0, 12.4 | 2.2 | 1.5, 2.3 |
| `set_text` | 3.8 | 5.2, 8.8 | 2.9, 3.4 | 1.3 | 0.9, 1.0 |
| `undo` | 5.4 | 6.1 | 4.9, 5.0 | 1.9 | 1.7, 1.7 |
| V1 moved under 30 items | 12.4 | 14.7, 22.2 | 8.1, 9.1 | 2.6 | 2.0, 2.3 |
| A dragged shot landing with its 30 items: by hand, following | 5.9 | 7.6, 14.1 | 2.5, 3.6 | 1.0 | 0.6, 0.9 |

The same film with every code shot taken out, release, before and now: a receipt with a fix to try 97 to 108 and 69 to 79, an `add_clips` 2.7
and 2.0; a receipt with nothing to fix and `get_timeline` the same.

Scrolling past 36 code shots of three moments, counted in instructions with the pointer pinned in the bench's own window (wherever a real one
rests, its hover doubles a pass): in a release build block 2 cost 6 % more than the code before it; now 1 to 2 %, and 7 % with 76 tied sounds.
In a debug build it is 15 to 26 % less than before block 2, because of the waveforms. What is left is drawing: a Canvas on each code shot, a
head and its target on each tied item. A zoom, a selection, a small edit and a move draw again exactly the views they did before block 2, and the
ticks.

- `scripts/check-edit-receipt.sh` (`ShotCostChecks`) pins causes 1 to 4 and the lookup as counted work: each page named once for each timeline
  a receipt looks at; three looks through the clips for a change with nothing tied or cut; no list of all clips for a plain edit, ties or
  not, nor to find one by its id; a clip of at most 800 bytes. Each red with its cause put back.
- `checks/instant-tooltip-wiring.sh` (section 7) keeps the ticks drawn only and their names told by the timeline's hover;
  `scripts/check-app-theme.sh`, `scripts/check-instant-tooltip-panel.sh` (section 8) and `scripts/check-motion-placement.sh` `shots` check which name shows where.
- The golden receipts and every check that was there are unchanged and green.

## Lessons

- **Time the whole, before and after, as soon as a part touches a path every edit takes**, on a real project. Parts that are each "well
  under the limit" added up to 8 %.
- A value that is copied everywhere is paid for everywhere: what few holders have goes behind one reference, and a question about one field
  of every clip doesn't copy the clips. The rules: [coding standards](../architecture/coding-standards.md), section 8.
- A limit in seconds on a synthetic case says a part isn't absurd, not that it costs nothing. Count the work instead.
