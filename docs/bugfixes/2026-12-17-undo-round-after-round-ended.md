# 2026-12-17 `undo round=true` found nothing to undo once the round had ended

## Symptom

An AI made a round of edits, paused for more than 30 seconds (it thought, or asked the user), then called
`undo round=true`. SkyCut answered "There is nothing from this round of AI edits to undo." and changed nothing, although the
banner still offered "Undo This Round" for the same edits, and that button worked. Found while planning the edit receipt
(docs/plans/2026-12-17-edit-receipt.md, section 12 item 2); Codex confirmed it in its review of the plan.

## Root cause

A round ends after `AISession.roundIdleSeconds` (30 s) without a call (`AIRound.finishRound`: phase `finished`). The router
starts a round for every tool whose policy says so, before it dispatches the call, and `undo` was one of them
(`AIToolRouter.Policy`: `startsRound` true). So the `undo round=true` call itself ran `beginIfNeeded`, which, outside a working
round, calls `startOver`: the snapshot became the current state and `changeCount` went to 0. Then `undoRound` saw no changes
and refused. The banner's button calls `undoRound` directly, with no router in between, so it never hit this.

Within a working round the call happened to work, but it was counted as a new change afterwards (`noteChange`): a second
`undo round=true` restored the snapshot again, saved another version and pushed another undo step.

## Fix

`undo round=true` belongs to the round it takes back. The router's `Policy` now takes the call's arguments: for `undo` with
`round=true` it starts no round (`startsRound` false) and is no change of its own (`undoesRound`: the router skips
`noteChange`). `undo version=` and `undo steps=` are unchanged: they still start a round and count as a change.
Files: `Sources/SrtFlow/AIToolRouter.swift` (`Policy`, `run`).

## Verification

- `scripts/check-project-versions.sh`, new `checks/ProjectVersions/RoundUndoChecks.swift`, through the real router
  (`AIToolRouter.routeValidated`) on a background project owned by the check's session: two `set_text` edits, the round
  ended (`finishRound`, what the idle timer runs), then `undo round=true` takes the round back to the starting state, starts
  no round and counts no change; a second `undo round=true` fails and changes nothing; after a new round and a replaced
  document (`invalidateDocumentGeneration`), `undo round=true` fails and keeps the new content.
- Reverse verification: with the old `Policy` (undo starting a round), the first undo fails with "nothing from this round"
  and the check is red; restored, green.

## Lessons

- A call that acts on "the current round" must not be the thing that starts a new one. When a tool's policy depends on its
  arguments, the policy takes the arguments: the router decides it once, before anything else runs.
- A button and a tool that do the same thing must go the same way, or one of them is untested: the banner's button never
  went through the router, so only the AI's path had the bug.
- The AI contract for rounds: docs/architecture/ai-control-mcp.md section 5 (rounds, undo).

## Follow-up (2026-12-17, Codex CXRCPT1 finding 1)

Taking the round back after it ended has a second risk: the person may edit by hand while the AI waits. Restoring the round's
snapshot then takes that edit back too. The round now keeps the timeline its last AI change left (`AIRound.noteChange`); the
AI's `undo round=true` is refused when the timeline differs from it ("changed after your last edit in this round", status
`changed_after_round`), and nothing changes. The banner's "Undo This Round" is the person's own choice and still restores.
After Stop, the Stop gate refuses the call as before. `RoundUndoChecks` covers both through the router; without the refusal the
hand-edit case is red (the undo went ahead and the edit was gone).

## Follow-up 2 (2026-12-18, Codex CXRCPT2 A)

The refusal also caught the round's own work: generate_subtitles and translate_subtitles count their change when they are
scheduled and commit later, so a legitimate `undo round=true` was refused. A commit made in the AI's own call context
(`AICallContext` for that project: a tool's perform, or a task the call started, a job landing later) now counts as the
round's (`AIRound.noteLanding`, from the project's one writer); queued AI work starts with the context of the call that
queued it (`AIWorkQueue`), not of whatever starts the queue. The refusal no longer advises `undo steps`, which pops the
shared undo stack and could take back the person's own edit first. `RoundUndoChecks` covers a job landing after the round
(red without the hook) and the advice (red with it). An AI edit, a hand edit, then another AI edit inside one round is not
caught (it wasn't before either; the banner's button does the same): B139, for PR 2's commit-level origin.

## Follow-up 3 (2026-12-18, Codex CXRCPT3 A)

"Any commit in the AI's context" was too broad. An AI save, or the autosave an AI edit scheduled (a task, so it inherits the
call's context), settles the person's pending subtitle or marker draft first, and that draft then counted as the round's and
was undone with it; a job started in an earlier round, landing after a newer round began, counted as the newer round's.
Drafts are now settled with no AI context (`endPendingTextEditing`): a hand edit, so the round undo refuses. Each round gets an
id when it begins; the router binds it into the call's context once the round has begun (`AICallContext.within`), and
`noteLanding` accepts only a landing that names the current round. `RoundUndoChecks` (`runRoundOwnershipChecks`) has both of
Codex's probes through the router, each red without its fix; `checks/project-versions-wiring.sh` pins where the router binds it.

