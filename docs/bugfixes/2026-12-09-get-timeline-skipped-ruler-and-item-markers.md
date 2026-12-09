# 2026-12-09 get_timeline skipped ruler markers and markers on texts, shapes and filters

## Symptom

The user put markers with notes on the ruler and asked an AI client, connected through MCP, to work from them. The AI
answered that SkyCut's timeline interface does not list the user's markers, so they cannot reach an AI through MCP.
get_timeline had no ruler markers, no markers on texts, shapes or filters, and nothing about which marker was selected.
Markers on media clips were listed, inside each clip's entry.

## Root cause

- The AI side of markers was written on 2026-09-27 (`8013b05a`, edit_clip's "rest of a clip"), when only media clips could
  carry markers: `AIClipDetails.summary` wrote a clip's visible markers into that clip's entry. On 2026-09-30 (`f74027d8`)
  markers came to texts, shapes, filters and the ruler through one `MarkerHost` model. The UI, saving and selection all went
  through that model; get_timeline kept its own clips-only copy, and nothing compared the two.
- No check asked "can the AI read everything the user can mark?". The checks covered the clip markers that existed and
  stayed green when new hosts appeared.

## Fix

- `TimelineState.markerOwners` (VideoEditClipMarker.swift) lists every owner that can carry markers. `AIMarkerSummary.list`
  walks it and reads each host's `visibleMarkers` through `markerHost(_:)`. A new kind of host goes into `markerOwners`
  once, and the AI sees it.
- get_timeline writes one top-level `markers` list, earliest first: `time` (timeline seconds), `note`, `color` (red left
  out), `on` (`ruler` or the item's id), `selected` (the marker in the selection, passed from `AITimelineTools`). Clip entries
  no longer carry markers; edit_clip's reply adds the edited clip's (`AIMarkerSummary.clip` in `AIClipEditPlan.summary`).
- The tool card and the guide map name the user's markers. The get_timeline topic gains a `markers` section with the user's
  decisions of 2026-12-09: markers are the user's notes, context by default, followed only when the user asks, read-only. The
  edit_clip topic says where a clip's current markers are and to keep the user's own when replacing them.
- Decisions and scope: [plan](../plans/2026-12-09-markers-for-ai.md). Long-term rules: [markers](../architecture/clip-markers.md)
  section 13.

## Verification

- `scripts/check-local.sh mcp` (every scan guard, then `scripts/check-mcp.sh`): green, all 12,323 MCP checks. The catalog is
  97,880 of 100,000 UTF-16 units with the longer get_timeline card. (On the dev Mac, Xcode 27.2's SwiftPM builds into a new
  layout the check scripts don't expect; these runs used a wrapper that adds `--build-system native`. CI was not affected.)
- Reverse validation of `MarkerSummaryChecks`: with `TimelineState.markerOwners` cut back to clips only, which is what
  get_timeline read before the fix, 10 of 12,323 checks failed. They named the missing ruler, text, shape and filter
  markers, the count, the order, the selected marker and the ruler marker past the end. With the fix restored, all passed.
- Reverse validation of `marker-wiring.sh`, on a copy of the sources: the selected marker not passed, the list not written,
  edit_clip's reply without the clip's markers, and a second AI file writing a markers key each turned it red with its own
  message. Restored, it was green.
- Not verified here: a real AI client calling get_timeline against an installed build, and how a model acts on the new
  guide section (the checks cover only its names and sizes).

## Lessons

- When a model is widened to new kinds (here: new marker hosts), every reader of the old kinds needs a look: the UI, saving,
  the export, and the AI's view. A reader with its own copy of "which things carry X" falls behind without a sound.
- Make the reader walk the model's own list of kinds, and make the check switch over the kinds with no default, so the next
  kind breaks the build of the check instead of passing quietly.
- An AI client saying "SkyCut can't give me this" is a bug report about the AI interface: it kept to the rules (no reading
  the project file behind SkyCut's back) and named the gap.
