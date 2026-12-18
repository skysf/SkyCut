# 2026-12-18 Undoing an AI round took back a hand edit made inside it

## Symptom

During one round of AI edits the person edits by hand (the AI edits, the person trims a clip, the AI edits again), or a job an
earlier round started lands inside this round and the AI edits after it. Then `undo round=true`, or the banner's Undo This
Round, puts the timeline back to where the round began: the person's trim, or the earlier round's job (generated subtitles, a
translation), goes with it, silently. Backlog B139, found by Codex CXRCPT2 and CXRCPT3 while reviewing the edit receipt's PR 1.

## Root cause

The round knew only two states: the snapshot from when it began, and the timeline as the AI's last change left it (`leftByAI`).
The AI's `undo round=true` was refused when the timeline differed from `leftByAI` (a hand edit after the AI's last change,
CXRCPT1 finding 1), but every AI change set `leftByAI` to the whole timeline again (`noteChange`), absorbing whatever had
landed before it: a hand edit between two AI changes, or an earlier round's job. Nothing recorded who made each change, so the
round could not tell its own work from anyone else's. The banner's button was not refused at all ("the person's own choice"),
so even a hand edit after the AI's last change went back with the round.

## Fix

Every change is marked with its origin as it commits (`EditOrigin`, from `VideoEditProject.documentDidChange`): the AI's, under
an AI call context for the project with the round it ran in (`AICallContext.round`), or the person's: a hand edit, their undo
or redo, or a saved state put back outside an AI call (`restoreTimeline`). The round records any change that is not its own
(`AIRound.othersChanged`): a hand edit, a state put back, a job of another round. The person's undo and redo don't count (they
only bring back states that were there before), and neither does a change that changes nothing (a trim handle grabbed and let
go). While others changed the round, `undo round=true` answers `changed_during_round` and the banner's popover shows why
instead of Undo This Round (`AIRound.undoRefusal`, `undoRound` refuses too): undo step by step with ⌘Z, or go back to the version
saved before the round. The AI's refusal when the timeline differs from how its last change left it stays
(`changed_after_round`). The round's own jobs landing later still count as the round's (the context names the round).

Files: `EditOrigin.swift`, `AIRound.swift`, `VideoEditProjectSaving.swift` (`documentDidChange`), `VideoEditProject.swift`
(`restoreTimeline` marks its change restored), `AIProjectTools.swift` (`undo`), `AIActivityBanner.swift`.

## Verification

`scripts/check-project-versions.sh`, `checks/ProjectVersions/RoundOriginChecks.swift`, through the real router: an AI edit, a
hand edit, an AI edit (both undos refuse, the hand edit stays); an earlier round's job landing inside the round followed by an AI
edit (both refuse, the landing stays); the person's undo and redo and a gesture that changed nothing inside a round (not others'
changes: the round is still taken back in one step). `RoundUndoChecks.swift` (PR 1's) now expects the banner to refuse a hand
edit after the round too. Reverse-verified: without the `othersChanged` refusal 9 checks go red; without the skip of changes
that change nothing, 2.

## Lessons

- "Who made it" can't be inferred from states afterwards: one later change makes any two states look alike. Record it where the
  change commits, once, for every change.
- A refusal that compares the whole timeline with a remembered state is defeated by the next legitimate change; a flag set by
  the foreign change itself is not.
- The long-term rules (what counts as the round's own, the refusals): [AI interface (MCP)](../architecture/ai-control-mcp.md)
  section 5 and [the edit receipt](../architecture/edit-receipt.md) contract 14.
