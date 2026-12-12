# 2026-12-13 A marker note could reach the project after Save or Quit

## Symptom

Type a note, leave the editor without Return and switch to a chat. In the review smoke,
the project still held the old note after three seconds and only updated when the next
popover opened. A save, Quit or an immediate get_timeline could miss the text.

## Root cause

The marker field kept the only draft in view state. SwiftUI set the presentation binding
to false immediately when the inactive popover closed, but deferred the content's
`onDisappear`. The timeline subtitle popover also waited for focus or disappearance,
though its draft already belonged to the project and was safe on save.

## Fix

The field writes through to a transient project draft with a fixed baseline and a
marker plus owner reference. Dismissal, Return, opening a different marker and
`endPendingTextEditing()` settle it synchronously. Only a changed note whose original
value still matches reaches the existing undoable edit. Deletion drops the draft.
The timeline subtitle binding settles the corresponding subtitle on dismissal too.

## Verification

`checks/ProjectSaves/MarkerDraftChecks.swift` reads saved and closed projects back from disk
and checks undo, consecutive editors, deletion and a competing edit. Removing the save
hook loses the text in both files. Without the handoff the first note disappears, and
without the baseline comparison a stale draft replaces the newer note.
`checks/project-file-wiring.sh` rejects the old marker and subtitle presentation setters
even with a separate submit handler. The [marker checklist](../architecture/clip-markers.md)
includes the inactive-window sequence.

## Lessons

Settle pending text where the project is read and when the presentation closes. Capture
the baseline once, as in [subtitle editing](../architecture/subtitle-track-visibility-and-layout.md)
and the [earlier subtitle case](2026-08-12-subtitle-editing-review-followups.md).
