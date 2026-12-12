# 2026-12-13 Hovering a marker left two points for its note

## Symptom

Place a note on a clip or the ruler and hover the cap. The white dot indicated a note,
but only slivers of its letters appeared. A clip could show its file name over them.

## Root cause

The cap proposed its 14 pt hit width to a SwiftUI overlay. A maximum width of 220 pt
still accepted that proposal. After 6 pt padding on each side, the text had 2 pt and a
three-line limit. Even a wider overlay could be covered by another row or clipped by
the scroll view. The enclosing clip also requested a separate tooltip.

## Fix

`MarkerStrip` now gives the shared `InstantTooltipController` one strip anchor and the
hovered cap's rectangle. The panel shows the marker time and, when present, its note.
The inner target keeps the panel while it contains the pointer. The four block views
can forward preview handoff directly without raising the block to draw a note.

`MarkerTooltipLayout` measures the padded content again at the chosen width. The
host's unconstrained ideal size alone measured one line even for a wrapped note.
An unusually tall note gets a second pass at up to 420 pt before truncation.

## Verification

- With the original strip, `checks/project-file-wiring.sh` failed on the missing panel,
  the old overlay, the shared time format and the missing strip anchor. It passes after the change.
- `scripts/check-app-theme.sh` measures empty, short, wrapped and oversized notes.
  Forcing the width to 14 pt failed all five sizes. Letting the last hover win failed
  both nesting tests. Ignoring pointer position failed the exit test.
- `scripts/check-instant-tooltip-panel.sh` passed 39 checks on the real, transparent
  test panel. Shifting the cap by half a strip, making the background white and allowing
  help during editing failed the corresponding checks at both positions.
- Live pointer movement remains on the pre-release [marker checklist](../architecture/clip-markers.md).

**Review update.** The [background dismissal case](2026-12-13-marker-editor-blocks-window-help.md)
removed window-wide suppression. The panel check now covers immediate reuse in both directions.
Trailing line breaks could also make the panel taller than the words. The display trims only the
outer whitespace. Without trimming, the off-screen short and empty measurements failed. The
[draft check](2026-12-13-marker-note-committed-too-late.md) verifies that saved text retains those characters.

## Lessons

Measure text with the width it will actually receive. Keep a small hit target independent
of the surface that displays its description. The placement and ownership rules live in
[Instant tooltips](../architecture/instant-tooltips.md) and [Clip markers](../architecture/clip-markers.md).
