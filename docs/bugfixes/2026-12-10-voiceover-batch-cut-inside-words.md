# 2026-12-10 Lines read in one Sky Studio request were cut apart inside a word

## Symptom

The user's frog narration (HeyGen Voice Turbo, the user's cloned voice, 8 lines read in 2 requests; Codex drove SkyCut) broke at
four places the user marked on the ruler:

- "…they can get dama—" 0.3 s of silence "-ged", a pause, "Here's the surprising part." The same at "stops" and "survived".
- After an on-camera clip that had replaced line 1, the "To find out…" clip began with 0.2 s of the replaced line's "spring?" in the
  narration voice, right after the on-camera "spring?".
- Two more the user had not marked: the last narration line ended in "lea—" ("leaves"; the rest went to the line replaced by the
  on-camera farewell), and the first line in the decay of "away".

It happened to every narration Sky Studio read in batches and this Mac transcribed (`subtitle_timing` aligned), whatever the voice
model. The recovery records on the user's Mac held 9 such narrations (HeyGen Voice Turbo, MiniMax Speech 2.8 HD) with 84 cuts:
66 (79%) were inside speech, the real pause starting 0.05–0.4 s after the cut. Within a batch's first 12 s 6 of 23 cuts were bad,
after that 60 of 61: short narrations rarely showed it, long ones nearly always did.

## Root cause

Two layers.

1. **The cut was placed by the recognizer's word times.** `SkyStudioVoiceSplit` looked for silence only between the end of the
   earlier line's last word and the start of the later line's first word, and with none there it cut in the middle of that gap.
   SpeechTranscriber gives word times back to back in 60 ms steps, folds the pause before a sentence into that sentence's first word
   (known since [2026-09-26](2026-09-26-pause-stretches-next-word.md)) and ends the sentence before it 0.1–0.5 s early, more so later
   in a long file. So the gap was 0–0.12 s wide, before the real pause, usually inside the last word. At the frog's "damaged. | Here's"
   seam the recognizer said "damaged." 31.02–31.32 and "Here's" 31.38–32.28; the word sounded until 31.73, the pause ran 31.74–32.15,
   and the cut fell at 31.35, −20 dBFS. The rest of the word became the head of the next line's file. The raw audio from Sky Studio
   was fine: clean 0.2–0.6 s pauses between sentences.
   cut_speech had learned the same lesson on 2026-10-14 ([case](2026-10-14-cut-speech-trusts-word-times.md)). The batch split,
   written on 2026-10-29 and used for ordinary narration since 2026-11-10, did not take it, and its checks could not catch it: their
   samples were all zero (so every spot was "quiet") and their word times left a gap between lines.
2. **0.3 s between lines.** `AIVoiceoverPlacement.gap` (2026-09-28, for macOS and Kokoro lines read one by one) also applied to lines
   cut from one Sky Studio read, whose pauses are already in the audio: a good cut made every pause 0.3 s longer than the read, a bad
   one put 0.3 s of silence inside the word.

## Fix

- `SkyStudioVoiceSeam` (new, pure): the words only say which line is which (by text, `SkyStudioVoiceSplit`) and where to look.
  Pauses are quiet runs of 0.1 s or more (10 ms windows under `AIVoiceWords.silenceRMS`, the gate the split already used),
  measured whole, and only one the earlier line's last word sounds before (where that word was heard) counts, so a comma pause
  folded into the start of that word never does and two cuts never share one. The search runs from the start
  of the earlier line's last word to the end of the later line's first word, and takes the pause that ends nearest the later line's
  first word, the earliest of equals (the recognizer puts that word across the pause before it). Only with a model's exact times
  (Eleven's characters, `timing` provider) does a pause spanning the gap between the two words' times win first, and one ending
  within 50 ms of the later word count as at it: this Mac's times run early and that gap sits on the wrong pause (CXVO3, CXVO4). With no pause, the cut goes in the quietest full 10 ms window (with fewer than three to look at, where the two words' times
  meet) and the slice says so (`Slice.startsWithoutPause`).
  How it got there, by review round: the first version took the longest quiet run. CXVO1 (gpt-6.2-astra): a comma pause folded
  into the earlier line's last word ("Ready, set, go.") can be longer than the pause between the lines, and after a one-word line
  the next cut could reuse what was left of the pause before it. CXVO2 (gpt-6.2-sol): with a model's exact times, the comma pause
  folded into the later line's first word ("等，先别动。") ended "at" that word while the real pause ended 6 ms before it; and a
  pause cut short by the search window was taken for ending there, so a one-word line could still be left silent.
  CXVO3 (gpt-6.2-sol): with this Mac's word times early, the comma pause before "go" met the gap between "go" and "Next" (or
  ended within 50 ms of "Next"), so the spanning rule or the tolerance took it again: the same mistake as CXVO1's, so the
  user was asked (their rule for a problem back after two fix rounds) and chose the rule above, "the earlier line's last word
  sounds before the pause", which also replaces round 2's weaker "some sound since the previous pause". CXVO4 (gpt-6.2-sol): the
  tail of the word before ("set" heard ending 40 ms early) or a breath still gave the comma pause a sound before it, and the
  exact-time rules picked it; as both CXVO3 and CXVO4 suggested, those rules now apply only to a model's own times. From CXVO4
  too: a line's boundary words for the search have letters or digits (not a lone "!"), and voice.note is assembled the same on
  every way a finished voiceover is found again.
  Why not `AISpeechCutPoints` itself: it takes the pause nearest the gap between the two words' times, which with the recognizer is
  an early guess.
- From the same reviews: a very short batch tries one sample per line before refusing (paid audio never gets stuck); word times
  that overlap in order are searched instead of refused; a word belongs to the line its letters are in (one heard as "\nGo"), and of
  the words heard at exactly one word's times the one that spells it is taken (not a lone "!" or a stray "zzz"); every range into
  the script is kept inside it, and `SubtitleCueWords.realigned` hands words back unchanged only for identical UTF-16, not for
  canonically equal text ("Cafe\u{301}" == "Café" read past the script and crashed, CXVO2); a seam between two pieces of one long
  line is not reported; the listening step and the voice.note sentence stay in get_job after the lines are in, also when the
  insertion is found by its clip ids.
- Each slice keeps its line's words by text (`Slice.words`), and `SkyStudioVoiceRender` takes them through
  `SkyStudioVoiceSplit.words(of:in:)`: with the cut in the pause, the later line's first word starts before the cut and would
  otherwise have landed in the earlier line's subtitles too. Recovery records written before (no list) keep the old rule.
- A seam without a pause: `unclear_seam_line_indices` in get_job and the result, a sentence in `voice.note` and a `next_step`
  telling the AI to have the user listen there (`SkyStudioVoiceCheckpoint.unclearSeamLines` / `unclearSeamStep`,
  `SkyStudioVoiceoverRun.unclearSeamNote`).
  The user chose this over merging the two lines into one clip: one clip per line is what subtitles, recovery and landing rely on.
- `AIVoiceoverPlacement.cloudGap` (0): lines read by Sky Studio land back to back. Inside a batch the voice's own pause is in the
  audio (the cut is in its middle); around each request the audio starts and ends with silence (measured 0.1–0.3 s and 0.2–0.4 s).
  Lines read on this Mac keep 0.3 s. `AIVoiceoverTool.starts(for:playhead:engine:)` picks the gap by engine; the add_voiceover guide
  and its `start` parameter say so.
- The frog project, repaired in place (user's choice) without a new paid read: the fixed split ran on its recovery batches and wrote
  six new line files next to the old ones (`… - seams fixed.m4a`, through `AIAudioFileWriter.writeVoiceover` as SkyCut does); then three
  `edit_clips` rounds through MCP: each clip's head trimmed in place (start and source_in moved together), the file swapped, the tail
  extended to the new cut. Every sentence starts where it did, so the picture, both subtitle tracks and the effects stayed; the 0.3 s
  gaps already there now sit inside pauses. SkyCut saved version v8 before the round.

## Verification

- `scripts/check-sky-studio.sh`, `VoiceSeamChecks` (new): word times shaped like the recognizer's and audio built from the levels at
  the frog's "damaged | Here's" seam. The cut lands in the pause, also when the pause is folded into the earlier line's last word; a
  stop's closure inside the word does not win; no pause: the cut goes in the short dip, or at the quietest window, and is flagged; a
  one-word line between two others; the later line's first word stays with its line, not with the earlier one; slices saved before
  still decode and find their words by time. Reverse validation on this machine: the old window turned 6 checks red (the cut at
  1.35 s, inside "damaged", as on the user's Mac); words by time turned the leak check red.
  After CXVO1, cases for each of its findings: a comma pause longer than the pause between the lines, a one-word line with a short
  pause after it, a 90 ms batch, overlapping word times, no pause with a run just under the gate and a quieter spot elsewhere,
  "\nGo", a lone "!" sharing its times with "Go", a seam inside one long line, the listening step after insertion. Reverse
  validation: nine sabotages at once, one per fix, turned exactly those nine checks red (the comma case cut at 1.08 s and the
  one-word case at 1.205 / 1.376 s, the numbers Codex predicted); restored, all 9,296 checks pass.
  After CXVO2, one case for each of its findings (exact times with the comma folded into "等，", "Wow." heard inside the pause
  before it, "Cafe\u{301}", words 4 ms apart in 90 ms, a stray "zzz" at "Go"'s times, a short last window), a core check that
  canonically equal text maps into the new one (`SubtitleWordChecks`), and in `scripts/check-voice-recovery.sh` an insertion found
  by its clip ids that keeps voice.note and next_step.
  Three more cases pin what the others could hide: a breath between the pause and "等" (only the spanning rule saves it), "。"
  timed across the pause (only the 50 ms tolerance), a one-word first line heard from the batch's start (only "after some sound").
  Reverse validation: each fix undone on its own turned its own check red (the cut at 1.53 s inside "等", 1.135–1.43 s for the
  silent "Wow." line, 0.175 s in the leading silence, 1.952 s in a short last window, 0.016 s inside a tiny batch's word, the
  stray word's index); the canonically equal text with the script's ranges unclamped crashed the check binary with the
  NSRangeException Codex predicted; voice.note assembled after the early return failed the recovery check. Restored: 9,316
  Sky Studio checks and 5,171 core checks pass.
- `checks/sky-studio-wiring.sh` section 22 (`checks/sky-studio-wiring/voice-split.sh`): `SkyStudioVoiceRender` takes a line's
  words through `SkyStudioVoiceSplit.words(of:in:)`, never by time. Reverse validation: the old filter in the render turns both
  of its rules red.
- `scripts/check-mcp.sh` (`VoiceChecks`): lines read by Sky Studio go back to back, this Mac's lines 0.3 s apart. Reverse
  validation: `cloudGap` back at 0.3 s turns it red (starts 1, 3.3, 5, 8.3 instead of 1, 3, 5, 8).
- `scripts/check-voice-recovery.sh` (`TimingChecks`, real App objects, fake Sky Studio): a three-line batch lands as three clips back
  to back; the fixture's tone has no pause anywhere, so both seams are cut at their quietest spot and reported
  (`unclear_seam_line_indices` [0, 1, 2], `next_step`, `voice.note`). Reverse validation: `cloudGap` at 0.3 s turns the first red
  (clips 0.3 s apart), the summary without the field turns the second red (null).
- Real data, read-only: the new `SkyStudioVoiceSplit` compiled into a replay tool and run on every batch in the recovery records on
  the user's Mac (the raw audio and this Mac's word times that the old split used): 84 cuts, 66 inside speech before, 1 after, and
  that one is flagged (a 60 ms gap at −60 dBFS the voice left between two sentences). The frog's cuts move from 11.91 / 17.82 /
  31.35 and 14.05 / 27.78 / 40.65 s to 12.285 / 18.265 / 31.945 and 14.70 / 28.37 / 41.225 s, all in pauses.
- Real paid run (user-approved, 13.3 credits, the user's cloned voices): four new narrations read by SkyCut 0.18.81 (HeyGen Voice
  Turbo English, 8 lines in 2 batches; MiniMax Speech 2.8 HD English; HeyGen Chinese; HeyGen English lines written to run into each
  other), then the new split replayed on their recovery records: 16 cuts, 8 inside speech as 0.18.81 placed them, 1 with the new
  split, and that one is flagged (a 60 ms gap at −62 dBFS where the voice ran two lines together; 0.18.81 had cut it at −11 dBFS).
  The Chinese cuts were in pauses before and stay there.
- The rule after CXVO1, replayed on all 100 real cuts (the 84 and the 16): 74 inside speech as 0.18.81 placed them, 2 with the new
  rule, both flagged at −64 dBFS. 5 cuts moved against the first version, each within the same pause between the two lines (split
  by a breath at −50 dBFS or a 10–20 ms blip; the speech after it is at −11 to −14 dBFS). None of the frog's cuts moved.
  After CXVO2 the same 100 cuts: the same 2 flagged and nothing else in speech; one Chinese cut moved to the other half of its
  pause; again none of the frog's.
  After CXVO3 ("the last word sounds before the pause"): all three rounds' cases pass and the 100 cuts give the same 2 in speech,
  both flagged, plus one flagged cut in a pause where the voice read "…every cell and" straight into "that sugar…" and
  breathed before "and" (the old rule put that cut before "and" without a flag). Reverse validation: without the rule
  both CXVO3 cases, the one-word first line and an all-silent batch go wrong.
  After CXVO4 (exact-time rules only for a model's times): cases for "set"'s tail and a breath before the comma pause, a lone "!"
  after the line's last word, a later resume of an already-inserted receipt; a wiring rule that the render passes exact times only
  for `timing` provider. Reverse validation: transcribed times treated as exact cut at 1.0 / 1.085 s (in the comma pause); the "!"
  as the line's last word cut at 1.58 s; the render passing exact times trips the wiring rule; voice.note not assembled on the
  receipt's return fails the recovery check. The 100 real cuts: 2 in speech, both flagged, 98 in pauses; the frog's cuts unchanged.
- The repaired frog timeline, rendered before and after from the clip files: the 0.2 s of the replaced line's "spring?" at 18.67 s is
  gone; "damaged", "stops", "survived", "away" and "leaves" play through to their natural end with no silence inside; mid-sentence the
  two renders correlate at 0.99 or more (every sentence where it was) and differ by +0.1 dB; all 45 + 45 subtitles unchanged.
- Real smoke of the released 0.18.82 (installed by its own update, 2026-12-10, 3 credits, in the background): HeyGen Voice Turbo
  read 8 English lines with the user's cloned voice in 2 batches (38.35 s and 22.58 s) and 5 Chinese lines in one (28.42 s).
  All 10 cuts lie in real pauses (−54 to −65 dBFS), none flagged; the clips land back to back (60.931 s on the timeline = the
  two batches' length); the replayed source gives the same 10 cuts. On the same audio the 0.18.81 rule (the longest quiet run
  between the two words' times) would have cut 4 inside a word ("skin", "bodies", "honey", 「扇」). The subtitles keep the
  script's text; their onsets still come from the recognizer (B122).

## Lessons

- A recognizer's word times are for knowing which words are where and for timing subtitles roughly, never for placing an audio cut:
  take the place from the audio, between the words the text says are on each side. Pinned in
  [Sky Studio jobs](../architecture/sky-studio-jobs.md) section 5 ("本机切句") and, for cut_speech, in
  [AI interface (MCP)](../architecture/ai-control-mcp.md) item 27.
- A check whose samples are all silence cannot fail on where a cut lands: give synthetic audio sound where the words are, and the
  word times the recognizer's habits.
- A constant written for one source (0.3 s between lines read one by one) quietly applied to a new source whose audio already held
  the gap. When a pipeline gains a new source, read the old constants it passes through.
- The longest pause is not the pause between two lines: a comma pause the recognizer folded into the last word can be longer.
  Pick a pause by what it is next to (the later line's first word) and never let two cuts share one pause; check each
  rule against the recognizer's habits in both directions (folded before a word, folded after it).
