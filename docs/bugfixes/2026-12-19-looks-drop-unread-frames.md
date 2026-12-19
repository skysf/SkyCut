# 2026-12-19 Looks dropped the frames they couldn't read, concluded from the rest, and hung on a timeline with a damaged file

## Symptom

Found by Codex's review of block 2's Neural Engine part (CXNE2, finding 7) and by its sweep, with a real file whose last three
quarters were missing (a download that stopped: macOS opens it and says 24 s, only its first 6 s can be decoded):

- `look text_scan=true` read 3 of its 12 frames and answered "No text stays on screen."
- `look file=… count=6` answered for one frame, with nothing about the other five; `look files` didn't count the file at all.
- edit_clip's subject focus on the missing part said "none found: filled around the centre", `remove_black_bars` measured one
  frame of five and said "none" (one dark frame would have been cropped as letterboxed).
- `look` at the timeline, and `inspect_video` without `file`, never answered: no error, no frame, a thread waiting for good.
- A fresh review of the fix found two neighbours. A clip whose file can't be opened at all (gone, on an ejected drive) plays as
  black in the preview: the look described that black, and inspect_video reported it as a black picture. And a file still being
  written, without its index yet, "has no picture. Use listen", was "sound only" among several, had "nothing to scan".

## Root cause

1. `AIFrameSampler.frames` returned only the pictures it got (`try?`), so its callers counted those and took them for all they
   had asked for. `vision_coverage` (new in this branch) counted them too, and called 3 of 3 complete.
2. Over media it can't read, `AVAssetImageGenerator` answers a plain request with an error at once (-11821), but a **composed**
   one (with a video composition, as the timeline's pictures are) never: its thread waits in `copyNextSampleBuffer`, and neither
   the task's cancel nor `cancelAllCGImageGeneration` ends it. A readable moment asked of the same generator after it never
   comes either; a new generator on the same composition answers it at once (measured 2026-12-19, macOS 26.7.3).
3. When a composed picture did fail with an error, `AIFrameComposer` drew the titles on black and passed that on as the moment's
   picture.
4. `(try? await asset.loadTracks(…)) ?? []` makes "macOS can't open it" and "it has no such track" the same empty list.

## Fix

- `AIFrameSampler.Read` carries the moments that weren't read beside the frames that were; every caller handles both. A look's
  entry for such a moment says `picture: not read` and nothing about what it shows; `vision_coverage.of` counts the frames asked
  for, `not_read` the unread ones, apart from what Vision didn't check. text_scan says that nothing stays on screen only with every
  one of them described, else how many it is from; black bars can't be told (and nothing is cut) with under half of the sampled
  frames read, and "none" names the frames it is from unless all were; subject focus says why; inspect_video lists the sampled
  pictures it read and says how many of how many, unless its scan looked at every frame.
- `AIFrameComposer` waits at most 15 s for a composed picture (`ComposedVideo`, through `BoundedReply`), then goes on with a new
  generator. The files on screen at that moment are read on their own first from then on, so a damaged file costs one such wait,
  not one per moment: each leaves AVFoundation threads behind for good. After three of them in one call its other moments aren't
  asked for. A picture that didn't come is an unread moment, never black.
- A timeline look names the clips on screen that the composition couldn't put in (`clips_without_picture`, as `motions_without_picture`
  does for cleaned-up motions), as the builder itself says (`Built.leftOut`), without guessing why. It still shows the rest: a missing
  logo must not hide the film. inspect_video names them too, at every sampled moment, and reports no black picture over one. A file
  macOS can't open is refused, or counted as not read, with the reason.

## Verification

- `scripts/check-neural-engine.sh`, `UnreadFrameChecks`: the damaged file through the real tools (text_scan, a timeline look, a
  file look, several files, subject focus, black bars, inspect_video), a shot without its frame, a clip whose file is gone and a
  file without its index. Before the fix: 19 of its checks red, the timeline look and inspect_video without an answer after 60
  and 90 s.
- `checks/neural-engine-wiring.sh`: every look counts unread frames; the composer's only composed request is inside its bound.

The review of that fix (CXNE3) found two things in it, both red before they were fixed:
- "Under half described" was no better a ground for "nothing there" than no threshold at all: two of three frames showed the same
  mark, which needs three sightings to count, and the answer was "No text stays on screen." Every negative answer now needs all the
  frames asked for, or says how many it is from.
- The check of the picture that never comes used this Mac's own image generator over the damaged file. On a Mac whose generator
  fails at once (a CI runner is a virtual one) it would have passed without the bound. A generator of the check's own now never
  answers, over a file with nothing wrong with it; taking the bound out turns it red wherever it runs.

The last review (CXNE4) found one more: inspect_video asked for the missing clips only where the picture was black, so a missing
overlay above good footage left its coverage "complete". Red before the fix; it now asks at every sampled moment.

## Lessons

- A helper that returns "what it could get" hides what it couldn't: return both, so no caller can mistake one for the other. A
  `try?` before `?? []` does the same: keep "couldn't open it" apart from "there is none".
- A framework's plain and composed requests fail differently over the same file. Give a composed one a bound, and expect what
  gave up to stay behind: limit how often that can happen.
- Look for what is missing where it should be, not where its absence happens to show: something else can fill the place.
- A share of the frames never proves that nothing is there. What was seen can stand on a part; "none" needs the whole, or its
  denominator in the same sentence.
- A check of a hang must bring the hang with it. One that relies on the platform to misbehave passes on a platform that doesn't.
- The long-term rule: [the Neural Engine](../architecture/neural-engine.md) section 2, item 4.
