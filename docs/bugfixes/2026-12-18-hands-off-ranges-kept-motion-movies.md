# 2026-12-18 Hand edits kept their motion movies from every clean-up

## Symptom

Found by CI on PR #619 (the edit receipt's PR 2, never released), run 50308463325, both attempts the same:

- `scripts/check-motion-placement.sh`, group `again`: 6 of 89 red, starting with "waiting: cleaned": `WebMotionCleanup.clean`
  deleted one of the film's two movies and marked one. The `cleanup` group passed.
- `scripts/check-e2e-gui.sh`: the real "Clean up motion files?" dialog said "There are no motion movies to delete in this
  project's folder." where it should show "Frees now".

For a user it would have been: move, trim or retype a motion by hand, and Clean Up Motion Files… keeps its movies, in that
film and in every other film with the same motion. The renders a retyped motion leaves behind would never go when the film
closes either: the waste the 2026-12-13 clean-up was made for (10 of 34 GB in two films).

## Root cause

Commit `5f50c4a4` (bisected: `824718f6` passes `again` 89 of 89, `5f50c4a4` fails the same 6) writes the person's hand
edits into the project file as hands-off ranges: a top-level `handsOff` key (format 42) whose ranges name each edited clip's
media by path (`file`, and `asset` while its content isn't hashed), motion movies too.

`ProjectMotionUse` (WebMotionFolderUse.swift), which reads project files for the clean-ups, counts any `motion-<64 hex>.mov`
named outside a clip with a page as a movie shown as an ordinary file, which "stays whatever anybody chose", by name, for every
folder; and every 64-hex run anywhere in a file beside the folder as a use. The ranges are neither: they record what the person
edited and use no movie. In the check, `undoMeanwhile` adds two clips of motion 0 by hand, its file names that movie in
`handsOff`, and every later case's motion 0 stayed (the file is among the projects found around them). In the E2E, both
motions are placed outside an AI call, so both films' files name both movies and nothing may go.

## Fix

`ProjectMotionUse` reads a project file as if it had no hands-off ranges: `ordinary` and `ordinary(of:in:)` walk the file
without the key, and `mentioned` looks for the 64 digits in the rest of the file (written again without the key; all of it
should that fail). The key is `ProjectHandsOff.fileKey`. The ranges are written as before, so nothing a fix may touch changes;
a range whose movie was cleaned up still holds every fix back (`HandsOffRecorder.placed`).

## Verification

- New case `handEditsUseNoMovie` in the `cleanup` group (checks/MotionPlacement/CleanupFolders.swift): a motion retyped and
  moved by hand, its file's ranges naming both renders; neither is a plain use or keeps a render, Clean Up lists both, the
  close takes the old one. Without the fix, the 3 assertions after the precondition are red (and the AI cases after it,
  12 of 201); with it, `cleanup` 201 and `again` 89 pass, as on main.
- The E2E's own steps without its windows (a scratch run): without the fix "no motion movies to delete"; with it the dialog's
  row, Clean Up deleting and marking both, and Render Again bringing both back.

## Lessons

- A field that names files is read by everyone who infers a use from a mention. When adding one, say whether it is a use and
  teach those readers in the same change: [Web-motion renderer](../architecture/web-motion-renderer.md), section 17.
- A check's films leak into later cases through the recent projects: a red far from its cause is worth reading backwards.
