# 2026-12-13 Closing a marker editor in the background blocked window help

## Symptom

Open a marker editor and switch to another app. After the editor closes, no control in
the original window shows help until another popover opens.

## Root cause

The shared tooltip controller remembered the editing strip and refused requests from
its window. The popover's binding became false at once. SwiftUI deferred the content's
`onDisappear`, the only callback that released the window.

## Fix

Removed that window state and both callbacks. The strip already checks its own
presentation state before requesting a note. The clip name can still appear.

## Verification

The review reproduced this with the real App and `NSPopover.performClose`.
`checks/project-file-wiring.sh` rejected both the old controller state and the popover
hooks. The panel check exercises note to clip to note in the same window. Repeat the
background close in the [marker checklist](../architecture/clip-markers.md).

## Lessons

The presentation binding records dismissal. Content teardown can come much later.
Keep help independent of that teardown as described in [Instant tooltips](../architecture/instant-tooltips.md).
