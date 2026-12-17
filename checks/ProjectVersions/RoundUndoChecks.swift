import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// `undo round=true` through the real router, after the round ended (docs/bugfixes/2026-12-17-undo-round-after-round-ended.md):
// the router used to start a new round for the undo call itself, which replaced the round's snapshot and zeroed its change
// count, so the undo found "nothing from this round". Also: a second undo changes nothing, and a project whose document was
// replaced since keeps its new content; a hand edit after the round is refused (never with undo steps advice), while the
// round's own job landing later (AICallContext of that call) is not (Codex CXRCPT2 A).

@MainActor
func runRoundUndoChecks(_ checks: Checks, media: Media) async throws {
    let start = media.startingState()
    let project = try makeProject("RoundUndo.skycut", in: media.work.appendingPathComponent("round-undo"), state: start)
    let session = "round-undo-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "RoundUndoCheck")
    defer {
        AIProjectSessions.shared.release(project)
        close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundUndoCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    func failed(_ result: JSONValue) -> Bool { result["isError"]?.boolValue == true }

    // A round of two edits through the router, then 30 s without a call (finishRound is what the idle timer runs).
    let first = await call(.setText, ["text": "Round edit 1", "start": 1, "duration": 1])
    let second = await call(.setText, ["text": "Round edit 2", "start": 2, "duration": 1])
    let round = AISession.shared.round(for: project)
    checks.require(!failed(first) && !failed(second) && round.changeCount == 2 && project.state != start,
                   "a round of two edits through the router (\(first.encodedString().prefix(160)))")
    round.finishRound()
    checks.require(round.phase == .finished, "the round has ended")

    let undone = await call(.undo, ["round": true])
    checks.require(!failed(undone), "undo round=true after the round ended takes the round back (\(undone.encodedString().prefix(200)))")
    checks.require(project.state == start, "the project is where the round began")
    checks.require(round.changeCount == 0 && round.phase != .working, "the undo started no round and counted no change")

    let undoneState = project.state
    let again = await call(.undo, ["round": true])
    checks.require(failed(again) && project.state == undoneState, "a second undo round=true finds nothing and changes nothing")

    // A round, then the document is replaced (another file opened into the project): the round's snapshot is not this document's.
    _ = await call(.setText, ["text": "Before the switch", "start": 3, "duration": 1])
    round.finishRound()
    project.invalidateDocumentGeneration()
    let replaced = project.state
    let stale = await call(.undo, ["round": true])
    checks.require(failed(stale) && project.state == replaced, "after the document was replaced, undo round=true changes nothing")

    // A round, then the person edits by hand (CXRCPT1 finding 1): the snapshot would take that edit back too, so it is refused.
    let edited = try makeProject("RoundUndoEdited.skycut", in: media.work.appendingPathComponent("round-undo-edited"), state: start)
    AIProjectSessions.shared.own(edited, session: session, client: "RoundUndoCheck")
    defer {
        AIProjectSessions.shared.release(edited)
        close(edited)
    }
    func callEdited(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(edited.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundUndoCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    _ = await callEdited(.setText, ["text": "AI edit", "start": 1, "duration": 1])
    let editedRound = AISession.shared.round(for: edited)
    editedRound.finishRound()
    edited.perform { $0.textOverlays[0].text = "Changed by hand" }
    let byHand = edited.state
    let refused = await callEdited(.undo, ["round": true])
    checks.require(failed(refused) && refused.encodedString().contains("changed after your last edit") && edited.state == byHand,
                   "a hand edit after the round: undo round=true is refused and the hand edit stays (\(refused.encodedString().prefix(160)))")
    checks.require(!refused.encodedString().contains("undo steps"),
                   "and it never advises undo steps, which would pop the person's own edit first")
    editedRound.undoRound(project: edited)
    checks.require(edited.state == start, "the banner's Undo This Round is the person's own choice and still restores")

    // The AI's own job landing after the round ended (generated subtitles, a translation): a task the call started commits
    // later, in that call's context. It is the round's own change: undo round=true is not refused and takes it back too.
    _ = await callEdited(.setText, ["text": "Job's round", "start": 1, "duration": 1])
    editedRound.finishRound()
    let context = AICallContext(session: session, client: "RoundUndoCheck", project: edited.shortID)
    let landing = AICallContext.$current.withValue(context) {
        Task { @MainActor in edited.perform { $0.textOverlays.append(TextOverlay(text: "Landed later", timelineStart: 3, duration: 1, row: 0)) } }
    }
    await landing.value
    let afterLanding = await callEdited(.undo, ["round": true])
    checks.require(!failed(afterLanding) && edited.state == start,
                   "a job of the round landing later is the round's: undo round=true takes the round back (\(afterLanding.encodedString().prefix(160)))")

    // Stop: right after it, the AI's undo round=true is refused by the Stop gate and changes nothing.
    _ = await callEdited(.setText, ["text": "Before Stop", "start": 2, "duration": 1])
    editedRound.stop()
    let stopped = edited.state
    let afterStop = await callEdited(.undo, ["round": true])
    checks.require(failed(afterStop) && afterStop.encodedString().contains("pressed Stop") && edited.state == stopped,
                   "after Stop, undo round=true is refused and nothing changes (\(afterStop.encodedString().prefix(160)))")
}
