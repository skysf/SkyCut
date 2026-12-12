# Marker notes, the time under the pointer, and names you can copy

> Plan, 2026-12-13. Section 1 holds the user's decisions from that day's discussion and an interactive mockup they approved.
> What is built and the rules that last go to the code, its checks and the architecture docs named in section 6; this file
> keeps the why and the order of work.

## 1. What the user decided (2026-12-13)

1. **Hovering a marker shows its time and its whole note.** Today nothing readable appears. A marker without a note shows its
   time. A long note is shown whole, not cut at three lines.
2. **The time next to the Play button follows the pointer** while it moves over the timeline, not only after a click. It is
   marked (the light green chip) while it shows the pointer's time, because Split and M still act at the playhead. When the
   pointer leaves, it shows the playhead again. While playing, the pointer changes nothing, as today.
3. **The name at the top of the inspector copies on a click** (video, audio, image, web motion), and says so for a moment.
4. **A sound from SkyCut's library shows its real name**, large («暴风雪 底噪垫»), with the number the AI uses under it
   (`sfx_0047`) and the clip's own number («片段 3fa91c07»). Each copies on a click. The same sound can be on the timeline
   several times with one `sfx_` number; the clip number is different for each, and every clip has one, the user's own
   videos too. The purpose: point an AI chat at exactly the right clip.
5. **The block on the timeline shows the real name too**, instead of `sfx_0047`.

## 2. What is there today (read at `d496de9d`)

- **The marker's bubble is laid out in a 14 pt wide box.** `MarkerStrip.pin` gives the cap `.frame(width: hitWidth)` and hangs
  the bubble on it with `.overlay`, so the bubble is offered 14 pt. `.frame(maxWidth: 220)` is an upper limit, not a wish, and
  `.fixedSize(horizontal: false, …)` keeps the offer: 14 − 2 × 6 pt of padding leaves 2 pt for the text, three clipped slivers.
  Reproduced alone on 2026-12-13. It has been so since markers came (`a62f5a3a`, 2026-08-10); every marker is affected.
- Widening it in place would not be enough. The rows below are drawn over the row it sits in, the scroll view cuts it at the
  window's edges, and over a clip the block's own name tooltip is up at the same moment: two bubbles at once.
- **The readout reads the playhead on purpose** (2026-08-08 case: «transport 时间 … 继续读 `time`»). This change replaces that
  one rule. Split, M and every other playhead action keep reading `time`.
- **`EditClip.name` is the file's name.** A library item's cached file is named after its id, so the user sees `sfx_0047`. The
  real titles are in the library lists (`AudioLibraryItem.title(chinese:)`); the project stores only the id (`remoteKey`).
- **The AI sees only `sfx_0047`** (`name` and `library_id` in get_timeline), so a pasted «暴风雪 底噪垫» matches nothing.

## 3. Design

### 3.1 Marker notes go to the shared tooltip panel

`InstantTooltipController`'s one panel already solves what the in-place bubble cannot: nothing clips or covers it, it flips up
when there is no room below, stays on the screen, shows one bubble at a time, and goes away on a click, a key or a scroll.

- `TooltipContent` gets a second look for notes: dark, white text, the time in semibold on its own line, the note under it, at
  most 220 pt wide and hugging a short note. Same shape (`TooltipContent.bubble`), same root clip. Standard tooltips do not
  change by a pixel.
- The whole note is shown. Only if it would be taller than the screen does the panel get wider first (up to about 420 pt), and
  only after that is it cut with «…» (double-click still opens the full note).
- The time is the marker's own time in the transport's format (`2:35.4`), one function for both.
- The bubble inside `MarkerStrip` goes, and with it `markerHovered` and its `zIndex` in the four block views: they existed
  only to lift that bubble. The pointer's hand-over of the preview picture (`onHoverMarker` → `markerPeek`) stays exactly as it is.
- **One anchor view per strip, not one per marker.** The pinned ruler re-evaluates on every scroll frame, so an AppKit view per
  marker would be paid for on every frame of a scroll. The strip's anchor plus the hovered cap's rectangle is enough.
- **The inner control wins.** Over a marker on a clip the pointer is over two things with a tooltip, and the order in which
  SwiftUI reports them is not known. Rule: a tooltip is not replaced by one whose control encloses it while the pointer is still
  inside the inner one. A pure function, checked in both orders. After the pointer leaves the marker for the block under it,
  the block's name may stay away until the next hover; no stack of tooltips for that.
- The strip withholds its marker notes while its editor is open. The clip's own name and other help remain available.
- Trim whitespace at the ends for display only. Keep the pending note and its original value on the project.
  Commit on Return, popover dismissal, opening a different marker and before saving or closing.

### 3.2 The readout follows the pointer

- A small pure value, `TransportReadout(time:peek:)`: the text, and whether it is the pointer's time. `TransportTimeLabel`
  listens to `$time` and `$peekTime` together and writes its state only when that value changes, so playing costs what it costs
  today (about ten updates a second, not twenty).
- The mark is the existing `chipText(_:normal:semibold:)` (Forest: accent on the light green chip; Classic: the macOS accent),
  drawn around the text, without semibold: nothing next to it may move by a point when the chip comes and goes.
- Over a marker the picture is held on the marker's frame, so the readout shows the marker's time.

### 3.3 Names and numbers in the inspector

- **One place decides what a clip is called on screen**: web motion → `OfficialWebMotionLabels.title`; a library item → its title
  in the interface language; anything else, or a title not known (offline, never loaded, taken out of the library) →
  `clip.name`. The timeline block and its tooltip, the inspector and «Between A and B» all ask it.
- `LibraryClipTitles`: `@MainActor @Observable`, library id → title in the current interface language, fed by the two
  `AudioLibraryStore`s and `AppLanguageStore`, written only when it changes. A body reads it only for a clip with a
  `remoteKey`, so only those blocks wake when the list arrives. Loading starts from an `onAppear` of such a block, never from a
  body, and never when the project has no library clip.
- The header: the name (15 pt, semibold), under it the library number (library clips only) and «Clip 3fa91c07»; the size and length line
  of video and images stays (same row when it fits, its own row when not). The clip number is the first eight characters of the id,
  the form get_timeline writes; a click copies the eight characters without the word «Clip». On the very rare collision the
  tools already refuse an ambiguous prefix instead of picking a clip.
- A click copies plain text and shows «Copied ✓» for 1.5 s: beside the name, and in place of a number (the narrowest column
  has no room beside it; its width is kept, nothing moves). A second copy restarts the time; another selected clip never
  shows it. Hover: the light fill and a small copy icon whose space is always there.
- **Inline, with no view of its own and no tooltip.** Every clip selection pays for what is in this header, and the
  preview-perf ratchet counts views, number fields and tooltips there (section 13 of its doc). Plain `Button`s in the
  inspector's own body cost nothing in those counts. Each button style owns hover. The inspector owns the copy
  confirmation. The name tries a second width only beside that confirmation.
- The header moves to its own file: `VideoEditInspector.swift` is at 587 of 600 lines.

### 3.4 The AI gets the same name

- get_timeline adds `title` to a library clip: the name the user sees. Left out for every other clip and while the list is not
  loaded (it starts loading, so the next read has it). `name`, `library_id` and `id` stay as they are.
- The guide's get_timeline topic, section `contents`, gets one or two sentences: what `title` is, and that the user can paste a
  name, a library number or a clip's eight characters from the inspector; match them to title / name, library_id or id.
  No card, schema or size limit changes.

## 4. Limits this work has to live with

- The preview-perf counts may not go up in a change that touches product code (`checks/PreviewPerf/baseline.json`; both
  scenarios select picture clips). That is why 3.3 is inline and 3.2 writes only on change. It is measured on CI only.
- 600 lines per file. New files open with what they do and what they don't.
- AGENTS.md has 6 bytes left; one more document adds 250. This plan's index line has to fit in 256 bytes, line break included.
- Three string tables (en, zh-Hans, es). «Copied» exists. New: «Clip %@» and the accessibility names of the copy buttons.
- The real App smoke can drive SwiftUI hover without moving the pointer by delivering enter, move and exit events
  to the hosting view with its tracking area number. The driver change ships separately.

## 5. Checks

Each new guard is seen red once with the fix taken out, and that is written down.

| What | Where | Red when |
| --- | --- | --- |
| The note goes through the tooltip panel, none is drawn inside the strip, one anchor per strip | the marker section of `checks/project-file-wiring.sh` | the old bubble is back |
| A short note is as wide as its text; a long one wraps at 220 pt and shows every line; no note shows the time; a note taller than the screen still fits | a measured off-screen check that runs in `check-all.sh` (as `checks/AppTheme/StateViewChecks.swift` does) | the note is laid out in the 14 pt box again |
| Inner control wins, in both orders; the pointer outside the inner one lets the outer replace it | same check, pure function | the rule is dropped |
| The real panel with a marker's note: place, size, dark look, flips up at the bottom edge; standard tooltips unchanged | `scripts/check-instant-tooltip-panel.sh` (local, graphical) | |
| Readout: playhead, pointer, back on leaving, after a click, while playing; written only when the text or the mark changes | `scripts/check-player-clock.sh` | only `time` is read |
| Titles: zh / en / es, no Chinese title, unknown id, web motion, an ordinary file | `scripts/check-audio-library.sh` | the title is not used |
| get_timeline: `title` on a library clip, absent otherwise; `name` and `library_id` unchanged | `checks/MCP/MusicLibraryChecks.swift` and a wiring line | the titles are not passed |
| The clip number equals get_timeline's id | `scripts/check-mcp.sh` | another form is used |
| Preview-perf counts | CI | a counted view gets into the header |

Off-screen pictures for the review, Forest and Classic, en / zh-Hans / es: the header at its narrowest and default width for a
library sound, a video, an image and a web motion clip, at rest, hovered and just copied; the marker bubble with a short note, a long
note and none; the readout at the playhead and under the pointer.

Before the next release, check the feel of moving a real pointer across the markers and copy buttons.

## 6. Docs

- Bug case `docs/bugfixes/2026-12-13-marker-note-two-points-wide.md` and its line in `INDEX.md`.
- `clip-markers.md` section 7 rewritten (notes are in the tooltip panel), section 6 and 12 where they name the bubble.
- `instant-tooltips.md`: the note look, the inner control wins, one anchor for many small targets.
- `timeline-drag-gestures.md` 5g and the 2026-08-08 case (a dated note): the readout shows `displayTime`; Split, M and the rest read `time`.
- `preview-perf-ratchet.md` section 12 item 3 (the readout) and `inspector-layout.md` (the header as a second example of «inline»).
- `timeline-clipboard.md` section 2: copied names are plain text on purpose and replace copied clips, like any other copy.
- `ai-control-mcp.md` section 4 item 23: `title`.
- This plan's index line in AGENTS.md, last commit.

## 7. Not in this change

- Markers stay read-only for the AI. Subtitle cues still have no markers.
- Copying names of texts, shapes, filters or of several selected clips.
- Renaming clips; showing a music track's artist; Chinese titles for music (the list has none: it shows the original title).
- The four older places that copy text to the clipboard keep their own code.

## 8. Order of work (one PR)

1. Marker notes: tooltip look, inner-wins rule, strip, guards, bug case.
2. The readout.
3. `LibraryClipTitles`, the one naming function, timeline block and tooltip.
4. The inspector header and its strings.
5. get_timeline `title` and the guide.
6. Docs, then the index lines (last commit).

The user chose Codex (gpt-6.3-astra, max) for implementation and Claude (Opus 5.5, max) for review before
the first push. A release is a separate decision.

## 9. Implementation notes (2026-12-13)

- The host measures an ideal size without a proposed width. The first layout attempt returned one line for a
  wrapped note. `MarkerTooltipLayout` measures the padded text again at each actual width.
- The existing web-motion label had a locale dependency. `ClipDisplayName` retains it as a SwiftUI dynamic
  property so both the text and its plain-string consumers refresh. The inspector uses the condensed system
  font at the same point size when a long name needs room beside the copy confirmation. In review, keeping hover
  in the inspector made a pointer crossing redraw the whole inspector. Moving it into the button style kept that
  work local in the reviewer's test.
- `get_timeline` already starts idle lists for credits. The same call supplies the title snapshot.
  In the rare case of an eight-character collision, `AIShortIDs` lengthens the ids in the reply. The inspector
  still copies eight characters and the tools reject any ambiguous prefix.
- The reviewer's real App smoke covered ruler and block notes, edges, zoom and scrolling, hover priority, selection,
  dragging and the paused and playing readout. It checked copies, repeated sounds, MCP matching and editing one
  placement, and unchanged selection counts. Only the feel of a real pointer needs a person.
