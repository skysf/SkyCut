# 2026-12-17 Splitting a narration clip moved its fade to the cut and deleted a subtitle line (B138)

## Symptom

On a copy of a WhyWithSky episode, `split_clip` on one narration clip on A1 (at 3.81 s), with linkage on, changed what plays
and lost a line of the user's subtitles, although a split should change nothing:

- the subtitle line over the right half ("is going to stop the Earth from spinning", 4.349–6.374 s) was deleted;
- the line across the cut (2.505–4.299 s) was shortened to end at the cut (3.81 s);
- the clip's 16 ms de-click fade-out moved to the cut, a dip in the middle of a sentence, and the clip's real end lost it.

Found by the edit receipt's acceptance run on real footage (docs/reports/2026-12-17-edit-receipt-baseline.md, section 12.5,
odd item 4): the receipt reported the split as four changes and a "cut on speech" at the join.

## Root cause

Two causes, both in code older than the receipt.

1. **The split copied every fade to the left piece** (`TimelineClipSplit.make`). The left piece is the original with a
   shorter window, so it kept its fade-out (and its picture fade-out and exit animation), now at the cut. The right piece was
   built new, without fades. Every narration clip here has 11 ms and 16 ms fades, so every split of one put a fade dip at the
   cut. On V1 the same happened to a picture's exit animation.
2. **Rule 11 only knew the clip a subtitle names** (`CaptionSourceFollow.plan`): its survivors were the same-id clip alone.
   After a split, the same-id clip is the left half; the words of a line over the right half sit on a clip the split just
   made, with a new id. So the line's speech "was gone" and it was deleted, and the line across the cut kept only its left
   part. The picture rule (rule 1) already counts a split's new pieces ("新切出来的新 id 照样认"); rule 11 did not.
   `timeline-linkage.md` listed the right half's later edits as a known limit, not the split itself.

## Fix

- `TimelineClipSplit.make`: the ends keep what happens at them and the cut gets none of it. The left piece keeps the head's
  sound fade-in, picture fade-in and entrance; the right piece takes the tail's sound fade-out, picture fade-out and exit
  (with its own length, `ClipPresetAnimation`'s invariant; the intensity goes along). Freeze insertion shares this split, so
  its right piece now ends with the clip's fade too.
- `CaptionSourceFollow.plan`: the clips an edit made count as survivors after the same-id clip (`LinkageCueFollow.segments`
  takes them in that order), so a copy of the same sound never takes a line the original still holds (rule 1's order), and
  a split keeps every line where it is.

## Verification

- `scripts/check-timeline-snap.sh`, group 1k (`checkSplitKeepsSubtitlesAndFades` in `checks/TimelineSnap/LinkageVoiceCues.swift`):
  a narration with 11 ms / 16 ms fades and two lines split at 5.81 s keeps both lines exactly, linkage reports nothing moved
  or deleted, the fades stay at the clip's own ends; a picture split keeps the entrance on the left and the exit on the right.
- Reverse verification: with `TimelineClipSplit.swift` and `VideoEditTimelineCaptionSource.swift` as before, all six
  assertions are red ("got [4.5, 5.81]", "got nil", fades `[[0.011, 0.016], [0, 0]]`); restored, 734 of 734 pass.
- `scripts/check-project-file.sh`'s split case asserted the bug ("the right half carries no effect, there is no head or
  tail at the cut") and now asserts the ends: no entrance at the cut, the exit with its length and intensity at the
  clip's own tail (the right half's), nothing on the left half's tail.
- `scripts/check-timeline-clipboard.sh` (82), `scripts/check-freeze-frame.sh` (128) and `scripts/check-project-file.sh` pass.

## Lessons

- A split is the one edit that must change nothing. Anything attached to an end (fades, entrance and exit) belongs to that end,
  not to whichever piece keeps the id.
- Every linkage rule that follows clips by id needs the clips an edit makes (splits, cut_speech's pieces), ranked after the
  same-id clip. The long-term rules: [linkage](../architecture/timeline-linkage.md) rule 11 and
  [copy, cut and paste](../architecture/timeline-clipboard.md) section 3.2.

## Follow-up (2026-12-18, Codex CXRCPT2 B and L)

The first fix took "any new piece of the same file" as the cue's new home. Two cases still lost or moved subtitles:

- a head cut (`cut_speech keep` on the start of a narration) deletes the original id, so the cue's host was "gone" and the
  line and its translation were deleted although their speech survived on the remaining piece;
- two overlapping playbacks of one recording split at the same second: a piece of the other playback could take a line.

Each new piece now knows the clip it was cut from (`EditClip.cutFrom`, set by `TimelineClipSplit`, never saved;
`TimelineLineage` leads chains of pieces made in one edit back to a clip that was there before). Rule 11 takes only the
host's own pieces (the same-id clip first), whether or not the original id survived; rule 1's ledger takes a V1 clip's own
pieces before any piece of no known origin. The rule also looks each clip up once per edit: with 2,000 clips one live update
took 2.08 s in the check's debug build before, 0.018 s now. Group 1m of `check-timeline-snap` covers the head cut with its
translation, the overlapping playbacks, a cut in the middle, two V1 playbacks of one file and the scale; each was red with
the old rule (the V1 case with the old piece order).

