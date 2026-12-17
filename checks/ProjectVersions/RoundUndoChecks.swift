import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// `undo round=true` through the real router, after the round ended (docs/bugfixes/2026-12-17-undo-round-after-round-ended.md):
// the router used to start a new round for the undo call itself, which replaced the round's snapshot and zeroed its change
// count, so the undo found "nothing from this round". Also: a second undo changes nothing, and a project whose document was
// replaced since keeps its new content.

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
}
