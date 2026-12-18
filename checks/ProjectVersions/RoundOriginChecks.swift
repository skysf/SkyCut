import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// B139 (edit receipt PR 2, docs/bugfixes/2026-12-18-round-undo-takes-back-hand-edits.md): who made each change (EditOrigin) is
// marked as it commits, so a round with someone else's change inside it is never undone as a whole, by the AI's undo round=true
// or by the banner's Undo This Round:
// - an AI edit, a hand edit, another AI edit (the second AI edit used to make the timeline "as the AI left it" again);
// - a job of an earlier round landing inside this round, then an AI edit (noteChange used to absorb it);
// - but the person's own undo and redo inside the round don't count (they only put back states that were there before), nor
//   does a gesture that changed nothing, and a round with only the AI's own changes is still taken back in one step.

@MainActor
func runRoundOriginChecks(_ checks: Checks, media: Media) async throws {
    let start = media.startingState()
    let project = try makeProject("RoundOrigin.skycut", in: media.work.appendingPathComponent("round-origin"), state: start)
    let session = "round-origin-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "RoundOriginCheck")
    defer {
        AIProjectSessions.shared.release(project)
        close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundOriginCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    func failed(_ result: JSONValue) -> Bool { result["isError"]?.boolValue == true }
    let round = AISession.shared.round(for: project)

    // An AI edit, a hand edit, another AI edit, all inside one round.
    _ = await call(.setText, ["text": "AI edit 1", "start": 1, "duration": 1])
    // A hand edit: no AI context (the step only closes its undo group, as a run loop pass would after a real event).
    AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.textOverlays[0].text = "Changed by hand" } }
    _ = await call(.setText, ["text": "AI edit 2", "start": 2, "duration": 1])
    let sandwiched = project.state
    checks.require(round.phase == .working && round.changeCount == 2 && !round.changedSinceAIChange(project),
                   "the second AI edit leaves the timeline as the AI left it (the old check saw nothing)")
    let refused = await call(.undo, ["round": true])
    checks.require(failed(refused) && refused.encodedString().contains("changed_during_round") && project.state == sandwiched,
                   "B139: undo round=true refuses a round with a hand edit inside it (\(refused.encodedString().prefix(160)))")
    checks.require(!round.undoRound(project: project) && project.state == sandwiched,
                   "B139: the banner's Undo This Round refuses it too and nothing changes")
    checks.require(project.state.textOverlays[0].text == "Changed by hand", "the hand edit stays")

    // A job of an earlier round lands inside this round; the next AI edit used to absorb it (noteChange).
    let job = AICallContext(session: session, client: "RoundOriginCheck", project: project.shortID).within(round)
    round.finishRound()
    _ = await call(.setText, ["text": "Round two", "start": 3, "duration": 1])
    let landing = AICallContext.$current.withValue(job) {
        Task { @MainActor in
            // A job's landing is one step of its own, as production wraps it (AIUndoGrouping.step).
            AIUndoGrouping.step(project.effectiveUndoManager) {
                project.perform { $0.textOverlays.append(TextOverlay(text: "Earlier round's job", timelineStart: 4, duration: 1, row: 0)) }
            }
        }
    }
    _ = await landing.value
    _ = await call(.setText, ["text": "Round two again", "start": 5, "duration": 1])
    let absorbed = project.state
    checks.require(!round.changedSinceAIChange(project), "the next AI edit absorbed the earlier round's job (as before the fix)")
    let lateUndo = await call(.undo, ["round": true])
    checks.require(failed(lateUndo) && lateUndo.encodedString().contains("changed_during_round") && project.state == absorbed,
                   "B139: an earlier round's job inside this round is not taken back (\(lateUndo.encodedString().prefix(160)))")
    checks.require(!round.undoRound(project: project) && project.state == absorbed, "nor by the banner's Undo This Round")

    // The person's own undo and redo inside a round put back states that were there before: the round is still the AI's.
    round.finishRound()
    let roundStart = project.state
    _ = await call(.setText, ["text": "Round three 1", "start": 6, "duration": 1])
    project.effectiveUndoManager?.undo()
    project.effectiveUndoManager?.redo()
    // A gesture that puts back what was there (a trim handle grabbed and let go) changes nothing: not others' change either.
    project.beginLiveEdit()
    project.liveApply { _ in }
    project.cancelLiveEdit()
    _ = await call(.setText, ["text": "Round three 2", "start": 7, "duration": 1])
    checks.require(round.undoRefusal(project, byAI: true) == nil && round.undoRefusal(project, byAI: false) == nil,
                   "the person's undo and redo, and a gesture that changed nothing, are not others' changes")
    let undone = await call(.undo, ["round": true])
    checks.require(!failed(undone) && project.state == roundStart,
                   "a round of the AI's own changes is still taken back in one step (\(undone.encodedString().prefix(160)))")
}
