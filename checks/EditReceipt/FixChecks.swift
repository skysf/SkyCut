import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// The receipt's fixes through the real router (edit receipt plan section 8, acceptance PR 2): a round cut inside a heard word;
// the read offers the cut moved into the pause after it; full access applies it at once (the word whole again, the state before
// saved as a version, one undo step takes it back); request approval answers needs_confirmation and applies only with the
// token; a stale revision applies nothing; a cut the person made by hand is never touched (the fix is held); the banner's
// "Fix these" applies the popover's own read (since the round's starting point) through the same path in request approval
// without asking, as the round's own change, counted as fixed; nothing applies while the person is dragging.

@MainActor
func runFixChecks(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("fixes")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("Fixes.skycut", in: folder, state: start)
    let session = "edit-receipt-fixes-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    let access = AIAccessStore.shared, mode = access.mode
    defer {
        access.setMode(mode)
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
    let clip = { String(project.state.mainClips[0].id.uuidString.prefix(8)) }
    var tail: Double { project.state.mainClips[0].sourceStart + project.state.mainClips[0].sourceDuration }
    func read() async -> (revision: String?, ready: [JSONValue], held: [JSONValue], changes: JSONValue) {
        let answer = await call(.getTimeline, ["changes": true])
        let fixes = answer["changes"]?["fixes"]
        return (fixes?["revision"]?.stringValue, fixes?["ready"]?.arrayValue ?? [], fixes?["held"]?.arrayValue ?? [], answer)
    }

    // s2w2 is 7.1–7.4 s of the take (its midpoint 7.25 heard); the pause after it ends at 7.6 s.
    _ = await call(.getTimeline, ["changes": true])   // the baseline: the untouched take
    access.setMode(.full)
    _ = await call(.editClip, ["clip_id": .string(clip()), "source_out": 7.3])
    let first = await read()
    let fix = first.ready.first
    checks.require(first.ready.count == 1 && fix?["kind"] == "cut_into_pause" && fix?["field"] == "source_out" && fix?["word"] == "s2w2",
                   "a cut inside a heard word is offered moved into the pause (\(first.changes.encodedString().prefix(400)))")
    checks.require((fix?["to"]?.doubleValue).map { $0 >= 7.4 && $0 <= 7.6 } == true, "into the pause after the word: \(fix?["to"] ?? .null)")
    checks.require(first.changes["next_step"]?.stringValue?.contains("apply_fixes=") == true, "the next step says to apply them")

    // Full access: applied at once, as one undo step of its own, the state before saved as a version.
    let undoDepth = project.effectiveUndoManager?.canUndo == true
    let applied = await call(.editClips, ["apply_fixes": .string(first.revision ?? "")])
    checks.require(applied["fixed"]?.arrayValue?.count == 1 && tail >= 7.4 - 1e-6 && applied["before_fixes_version"] != nil,
                   "full access applies the fix: the cut is past the word (\(applied.encodedString().prefix(300)))")
    checks.require(undoDepth && project.effectiveUndoManager?.undoActionName == EditFixApply.undoName,
                   "the fixes are one undo step of their own, named (\(project.effectiveUndoManager?.undoActionName ?? "nil"))")
    let whole = await read()
    checks.require(whole.changes["changes"]?["words"]?["clipped"]?.arrayValue?.isEmpty != false, "the word is whole again")
    checks.require(whole.ready.isEmpty && whole.changes["changes"]?["cuts"]?.arrayValue?.allSatisfy { $0["clean"] == true } == true,
                   "the cut reads clean and nothing is offered back (FixBackChecks: the other kinds)")
    let again = await call(.editClips, ["apply_fixes": .string(first.revision ?? "")])
    checks.require(again.encodedString().contains("stale_revision"), "the same revision again applies nothing (\(again.encodedString().prefix(200)))")
    _ = await call(.undo, ["steps": 1])
    checks.require(abs(tail - 7.3) < 1e-6, "one undo step takes the fix back (\(tail))")

    /// A fresh round that cuts inside the word again: the take whole, read (the baseline moves past it), then the cut and a read.
    func clipAgain() async -> (revision: String?, ready: [JSONValue], held: [JSONValue], changes: JSONValue) {
        _ = await call(.editClip, ["clip_id": .string(clip()), "source_out": 9])
        _ = await read()
        _ = await call(.editClip, ["clip_id": .string(clip()), "source_out": 7.3])
        return await read()
    }

    // A stale revision: the project changed after the read.
    let stale = await clipAgain()
    checks.require(stale.ready.count == 1, "a fresh round clips the word again (\(stale.changes.encodedString().prefix(200)))")
    _ = await call(.editClip, ["clip_id": .string(clip()), "volume_db": -3])
    let refused = await call(.editClips, ["apply_fixes": .string(stale.revision ?? "")])
    checks.require(refused.encodedString().contains("stale_revision") && abs(tail - 7.3) < 1e-6,
                   "a stale revision applies nothing (\(refused.encodedString().prefix(200)))")

    // Request approval: asks with the list, applies only with the token.
    access.setMode(.ask)
    let asked = await clipAgain()
    let question = await call(.editClips, ["apply_fixes": .string(asked.revision ?? "")])
    let token = question["confirm_token"]?.stringValue ?? ""
    checks.require(question["status"] == "needs_confirmation" && !token.isEmpty && abs(tail - 7.3) < 1e-6,
                   "request approval asks first and applies nothing (\(question.encodedString().prefix(200)))")
    let confirmed = await call(.editClips, ["apply_fixes": .string(asked.revision ?? ""), "confirm_token": .string(token)])
    checks.require(confirmed["fixed"]?.arrayValue?.count == 1 && tail >= 7.4 - 1e-6, "and applies with the user's token")
    _ = await call(.undo, ["steps": 1])

    // The banner's "Fix these": the popover's read since the round's starting point, the same path, in request approval
    // without asking, the round's own change, counted as fixed.
    let round = AISession.shared.round(for: project)
    _ = await clipAgain()
    let popover = try await EditReceiptTool.read(project, since: round.beforeVersion ?? "", reader: .popover)
    let shown = popover?.outcome.receipt.fixes?.revision ?? ""   // the list the popover shows: "Fix these" applies it
    project.beginLiveEdit()
    let dragging = await EditFixApply.fromBanner(project, revision: shown)
    project.cancelLiveEdit()
    checks.require(dragging == .refused(.busy, why: dragging.why, held: []), "nothing applies while the person drags: \(dragging)")
    let counted = round.fixedCount
    let banner = await EditFixApply.fromBanner(project, revision: shown)
    checks.require(banner.fixed == 1 && tail >= 7.4 - 1e-6 && round.undoRefusal(project, byAI: false) == nil
                   && round.fixedCount == counted + 1, "the banner applies it in request approval, as the round's own (\(banner))")
    project.effectiveUndoManager?.undo()   // the person's ⌘Z takes the banner's fixes back
    checks.require(abs(tail - 7.3) < 1e-6, "one ⌘Z takes the banner's fixes back")

    // A cut the person made by hand is never touched: the same clipped word, cut by hand.
    try await checkHandCutUntouched(checks, media: media, call: call)
    try await checkSeamAndFile(checks, media: media)
}

/// A cut between two clips on V1 moves with a ripple (what follows makes room, nothing overlaps, no black opens); a media file
/// replaced at its path after the read (the timeline still equal) applies nothing.
@MainActor
private func checkSeamAndFile(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("fixes-seam")
    let take = folder.appendingPathComponent("take.mov")
    try FileManager.default.copyItem(at: media.talk, to: take)   // the same bytes: the seeded words are its words
    var start = TimelineState()
    start.mainMagnet = false
    start.mainClips = [EditClip(sourceURL: take, sourceDuration: 9, timelineStart: 0, info: media.talkInfo)]
    let project = try makeProject("Seam.skycut", in: folder, state: start)
    let session = "edit-receipt-seam-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func ask(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: tool, begin: { true }).result
        return (try? JSONValue.decode(Data((result["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").utf8))) ?? result
    }
    AIAccessStore.shared.setMode(.full)
    _ = await ask(.getTimeline, ["changes": true])
    // The take split at 7.3 s (inside "s2w2"), the second half starting in the pause at 7.55 s, in place.
    let split = await ask(.splitClip, ["time": 7.3])
    let version = split["before_round_version"]?["id"]?.stringValue ?? ""
    let second = { project.state.mainClips.sorted { $0.timelineStart < $1.timelineStart }[1] }
    _ = await ask(.editClip, ["clip_id": .string(String(second().id.uuidString.prefix(8))), "source_in": 7.55])
    let read = await ask(.getTimeline, ["changes": true])
    let revision = read["changes"]?["fixes"]?["revision"]?.stringValue ?? ""
    checks.require(read["changes"]?["fixes"]?["ready"]?.arrayValue?.count == 1,
                   "the seam's cut on speech is offered (\(read["changes"]?["fixes"]?.encodedString().prefix(300) ?? "nil"))")
    let applied = await ask(.editClips, ["apply_fixes": .string(revision)])
    let first = project.state.mainClips.sorted { $0.timelineStart < $1.timelineStart }[0]
    checks.require(applied["fixed"]?.arrayValue?.count == 1 && first.sourceStart + first.sourceDuration >= 7.4 - 1e-6
                   && abs(second().timelineStart - first.timelineEnd) < 1e-6 && abs(second().sourceStart - 7.55) < 1e-6,
                   "on V1 the cut moves with a ripple: what follows makes room and keeps its own head (\(applied.encodedString().prefix(300)))")
    _ = await ask(.undo, ["steps": 1])

    // Read again against the version from before the round (the cut is new there), then the take is replaced at its path: the
    // timeline is still equal, the file is not, and nothing is applied.
    let since = await ask(.getTimeline, ["changes": true, "since": .string(version)])
    let fresh = since["changes"]?["fixes"]?["revision"]?.stringValue ?? ""
    checks.require(!fresh.isEmpty && since["changes"]?["fixes"]?["ready"]?.arrayValue?.count == 1,
                   "a since read offers the fix too (\(since["changes"]?["fixes"]?.encodedString().prefix(200) ?? "nil"))")
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: take.path)
    let replaced = await ask(.editClips, ["apply_fixes": .string(fresh)])
    let firstNow = project.state.mainClips.sorted { $0.timelineStart < $1.timelineStart }[0]
    checks.require(replaced.encodedString().contains("stale_revision") && replaced.encodedString().contains("media file")
                   && abs(firstNow.sourceStart + firstNow.sourceDuration - 7.3) < 1e-6,
                   "a media file replaced after the read applies nothing (\(replaced.encodedString().prefix(200)))")
}

/// The person cuts inside the word by hand; the AI reads the changes: the fix is held, applying finds nothing ready, the cut stays.
@MainActor
private func checkHandCutUntouched(_ checks: Checks, media: Media, call: (MCPToolName, [String: JSONValue]) async -> JSONValue) async throws {
    let folder = try media.seededFolder("fixes-by-hand")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("ByHand.skycut", in: folder, state: start)
    let session = "edit-receipt-by-hand-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func ask(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: tool, begin: { true }).result
        return (try? JSONValue.decode(Data((result["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").utf8))) ?? result
    }
    AIAccessStore.shared.setMode(.full)
    _ = await ask(.getTimeline, ["changes": true])
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 7.3 } }
    let read = await ask(.getTimeline, ["changes": true])
    let fixes = read["changes"]?["fixes"]
    checks.require(fixes?["ready"]?.arrayValue?.isEmpty == true
                   && fixes?["held"]?.arrayValue?.contains { $0["why"]?.stringValue?.contains("by hand") == true } == true,
                   "a cut the person made is held, never offered (\(fixes?.encodedString().prefix(300) ?? "nil"))")
    let tried = await ask(.editClips, ["apply_fixes": .string(fixes?["revision"]?.stringValue ?? "")])
    checks.require(tried.encodedString().contains("nothing_to_fix") && abs(project.state.mainClips[0].sourceDuration - 7.3) < 1e-6,
                   "applying finds nothing ready and the person's cut stays (\(tried.encodedString().prefix(200)))")
}

extension EditFixApply.BannerOutcome {
    var why: String {
        if case .refused(_, let why, _) = self { return why }
        return ""
    }

    /// How many fixes landed (0 when refused).
    var fixed: Int {
        if case .applied(let fixed, _) = self { return fixed.count }
        return 0
    }
}
