# Markers for the AI: get_timeline lists every marker

> Plan, 2026-12-09. Section 2 holds the user's decisions from that day's discussion. What is built and the rules that
> last are in the code, its checks and [Markers](../architecture/clip-markers.md) section 13; this file keeps the why.

## 1. Why

- The user put markers on the ruler, with notes, and asked an AI client to work from them. The AI answered that SkyCut's
  timeline interface does not list them, so MCP cannot give them to an AI. It was right.
- Since 2026-09-27 (`8013b05a`, edit_clip's "rest of a clip") the AI could read and replace markers on media clips only:
  get_timeline showed a clip's visible markers in that clip's entry. On 2026-09-30 (`f74027d8`) markers came to texts,
  shapes, filters and the ruler, and the AI side was not extended; no check noticed. The AI could not read ruler markers,
  markers on texts, shapes or filters, or which marker the user had selected.

## 2. Decisions (user, 2026-12-09)

1. **One kind of marker, read by people and the AI alike.** Splitting markers into "for people" (notes hidden from the AI)
   and "for the AI" (places the AI should act) was discussed and dropped as too complex
   (「感觉这样分类是不是复杂了，还是就一个标记，人和AI都能看，更好吧？」). Colours stay the user's own convention: "only the
   blue markers" works because the AI reads colours.
2. **Read-only first** (「可以，先只读」). No tool adds, changes or removes a ruler, text, shape or filter marker by itself
   (moving or deleting an item still takes its markers along, as in the UI). edit_clip's `markers` (replaces one media
   clip's markers) stays as it is. Letting the AI write markers is a later step and a separate decision; it would go marker
   by marker, never by replacing a whole list it may have read incompletely.
3. **Every marker carries its time**: the timeline second it sits on (the user asked whether SkyCut tells the AI which
   second a marker is on).
4. **Markers are the user's notes.** The AI treats them as context, edits from them only when the user asks it to work
   from the markers (or points at one), and names a note it skipped because it is not an edit (a reminder, a question).
   It cannot remove a marker it has handled, so it says which ones it did.

## 3. What get_timeline returns

- A top-level `markers` list, left out when there are none, in time order. Each entry: `time` (timeline seconds, three
  decimals like every other time), `note` (left out when empty), `color` (left out when red, the default), `on` (`ruler`,
  or the id of the clip, text, shape or filter it sits on) and `selected` (true only on the marker the user selected).
- Only what the user can see: a marker trimmed out of its clip's or overlay's window is hidden, not deleted (clip-markers.md
  section 1), and is left out. Ruler markers past the end of the timeline are listed.
- A clip marker sits on a source frame; its `time` is where that frame is on the timeline now, after moves, trims and speed
  changes. A ruler marker's time is its absolute second.
- Clip entries no longer carry `markers`: one list, no duplicates. edit_clip's reply still shows the edited clip's markers
  in the shape its `markers` parameter takes.
- get_timeline's tool card names the user's markers and carries decision 4 in short (act on one only when the user asks),
  pointing to the guide before working from them: most AIs read cards, not guide topics. The guide map names markers. The
  guide's get_timeline topic gains a `markers` section (decision 4 in full). edit_clip's `markers` parameter says "only if
  asked" and to resend the user's own, and its `animation_markers` section says where a clip's current markers are.

## 4. Not in this step

- The AI writing markers: adding them on the ruler, changing or deleting one, marking a note done.
- Markers on subtitle cues: cues are not marker hosts (clip-markers.md, opening paragraph).
- get_timeline's `selected` lists selected clips, texts and filters but not shapes or subtitle cues. Found during this work;
  noted in the PR, not changed here.

## 5. Steps (one PR)

1. Model: `TimelineState.markerHosts`, every owner carrying markers right now with its host, in one pass, next to
   `markerHost(_:)`.
2. `AIMarkerSummary` (new file): the list for get_timeline, and one clip's markers for edit_clip's reply.
3. Wiring: `AITimelineSummary` writes the list; `AITimelineTools` passes the selected marker; `AIClipDetails` stops writing
   `markers`; `AIClipEditPlan` puts the clip's markers in edit_clip's reply.
4. Texts: get_timeline's card, the guide map, the get_timeline and edit_clip topics.
5. Checks: `checks/MCP/MarkerSummaryChecks.swift` covers every host kind through an exhaustive switch over `MarkerOwner`, so a
   new kind does not compile until it is covered. It also covers hidden markers left out, time conversion, order, defaults
   left out and the selected marker. `checks/MCP/marker-wiring.sh` checks that the selected marker is wired and that marker
   JSON is built only in `AIMarkerSummary`. Reverse validation: drop the ruler from the list and the check goes red.
6. Docs: clip-markers.md section 13, ai-control-mcp.md item 17, a bug case and its index line, this plan's line in
   AGENTS.md (last commit).
7. Review: Gemini 4 Neon at xhigh (the user's choice for this change), then the merge slot.
