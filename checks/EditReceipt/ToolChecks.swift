import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// get_timeline changes=true through the real router (docs/plans/2026-12-17-edit-receipt.md section 7): the rolling baseline is
// captured when a change commits, however it lands (a router call or a job's own perform), moves only to what a completed
// read compared and never back; no baseline (a new document, a restart) asks for since; since=<id> compares with a saved
// version and leaves the baseline alone; an unknown id lists the ones there are; the call starts no round.

@MainActor
func runToolChecks(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("tool")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("Tool.skycut", in: folder, state: start)
    let session = "edit-receipt-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: tool, begin: { true }).result
        let text = result["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
        return (try? JSONValue.decode(Data(text.utf8))) ?? result
    }

    // A new document: no baseline yet (the session takes it again, as open_project would).
    project.invalidateDocumentGeneration()
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    let none = await call(.getTimeline, ["changes": true])
    checks.require(none["changes"]?["status"] == "no_baseline", "a document without a change since it opened has no baseline (\(none.encodedString().prefix(200)))")

    // A change landing outside a router call (as a voice change or an upscale lands) is captured too.
    project.perform { $0.mainClips[0].volume = 0.5 }
    let round = AISession.shared.round(for: project)
    let changes = round.changeCount
    let first = await call(.getTimeline, ["changes": true])
    checks.require(first["changes"]?["changes"]?.arrayValue?.count == 1, "a job's own change (the sound's volume) is in the first read (\(first["changes"]?["summary"]?.stringValue ?? "nil"))")
    checks.require(round.changeCount == changes && round.phase != .working, "reading the changes starts no round and counts no change")
    let quiet = await call(.getTimeline, ["changes": true])
    checks.require(quiet["changes"]?["summary"]?.stringValue?.hasPrefix("No changes.") == true,
                   "the read moved the baseline: nothing changed since (\(quiet["changes"]?["summary"]?.stringValue ?? "nil"))")

    // A round through the router: its first change names the version from before it.
    let trimmed = await call(.editClip, ["clip_id": .string(String(project.state.mainClips[0].id.uuidString.prefix(8))), "source_out": 7.2])
    let version = trimmed["before_round_version"]?["id"]?.stringValue
    let after = await call(.getTimeline, ["changes": true])
    checks.require(after["changes"]?["words"]?["clipped"]?.arrayValue?.isEmpty == false, "the trim inside a word shows as clipped")
    checks.require(after["timing"]?["analysis_ms"] != nil && after["next_step"] != nil, "with its timing and a next step")

    if let version {
        let since = await call(.getTimeline, ["changes": true, "since": .string(version)])
        checks.require(since["compared"]?.stringValue?.contains(version) == true && since["changes"]?["words"]?["lost"]?.arrayValue?.isEmpty == false,
                       "since=\(version) compares with the saved version: the trimmed words are lost there (\(since["compared"]?.stringValue ?? "nil"))")
        let still = await call(.getTimeline, ["changes": true])
        checks.require(still["changes"]?["summary"]?.stringValue?.hasPrefix("No changes.") == true, "since leaves the rolling baseline where it was")
    } else {
        checks.require(false, "the round's first change names before_round_version (\(trimmed.encodedString().prefix(200)))")
    }
    let unknown = await call(.getTimeline, ["changes": true, "since": "v99"])
    checks.require(unknown["isError"] == true || (unknown.encodedString().contains("invalid_parameter") && unknown.encodedString().contains("v99")),
                   "an unknown version is refused with the ones there are (\(unknown.encodedString().prefix(200)))")

    // The baseline moves only forward: an older receipt finishing late leaves a newer one's.
    let baselines = EditReceiptBaselines.shared
    let older = baselines.nextReceipt(), newer = baselines.nextReceipt()
    var newerState = project.state
    newerState.masterVolume = 0.9
    baselines.advance(project, generation: project.documentGeneration, to: newerState, identities: [:], receipt: newer)
    baselines.advance(project, generation: project.documentGeneration, to: start, identities: [:], receipt: older)
    checks.require(baselines.baseline(of: project)?.state.masterVolume == 0.9, "a receipt that finishes after a newer one doesn't move the baseline back")
}
