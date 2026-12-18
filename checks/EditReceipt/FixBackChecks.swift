import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// A fix is never offered back once applied (acceptance 13.5 item 1: in full access the AI applies what is ready, so a reverse
// offered would loop), swept over every fix kind through the real router: applied, then read, nothing is ready and the spot
// reads as fixed. A resync (another file's sound in its picture's link group, as a voice change lands, slid 0.2 s late: the
// read before the fix left the baseline at the drift) reads in step; undone, it drifts again with the resync offered; the
// slide itself undone instead of fixed reads in step too. A click fade (a loud hard cut whose words aren't known) leaves no
// click hint. The cut moved into a pause: FixChecks.

@MainActor
func runFixBackChecks(_ checks: Checks, media: Media) async throws {
    AIAccessStore.shared.setMode(.full)
    try await checkResyncNotOfferedBack(checks, media: media)
    try await checkSpeedChangeUndone(checks, media: media)
    try await checkClickFadeNotOfferedBack(checks, media: media)
}

/// A headless project's own router call (the AI's): the answer's JSON.
@MainActor
private func caller(_ project: VideoEditProject, session: String) -> (MCPToolName, [String: JSONValue]) async -> JSONValue {
    let router = AIToolRouter(lines: AICallLines())
    return { tool, arguments in
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: tool, begin: { true }).result
        return (try? JSONValue.decode(Data((result["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").utf8))) ?? result
    }
}

private func ready(_ read: JSONValue) -> [JSONValue] { read["changes"]?["fixes"]?["ready"]?.arrayValue ?? [] }

/// A read's ready fixes, sync findings and cuts; nil unless its receipt came back with all three (a missing answer never passes
/// a "nothing offered" check: Codex CXRCPT10).
private func shown(_ read: JSONValue) -> (ready: [JSONValue], sync: [JSONValue], cuts: [JSONValue])? {
    guard let changes = read["changes"], let ready = changes["fixes"]?["ready"]?.arrayValue, let sync = changes["sync"]?.arrayValue,
          let cuts = changes["cuts"]?.arrayValue else { return nil }
    return (ready, sync, cuts)
}

@MainActor
private func checkResyncNotOfferedBack(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("fixes-back-resync")
    let group = UUID()
    var picture = media.talkClip()
    picture.linkGroup = group
    // The take's own sound as a file of its own, linked like a changed voice: 8 s of it (silent at both ends: no click to fix
    // there), so the film's length stays the picture's while it slides.
    var voice = EditClip(sourceURL: media.work.appendingPathComponent("talk.wav"), isAudioOnly: true, sourceDuration: 8, timelineStart: 0)
    voice.linkGroup = group
    var start = TimelineState()
    start.mainClips = [picture]
    start.audioTracks = [EditLane(clips: [voice])]
    let project = try makeProject("Resync.skycut", in: folder, state: start)
    let session = "edit-receipt-fixes-back-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let ask = caller(project, session: session)
    var at: Double { project.state.audioTracks[0].clips[0].timelineStart }
    let slide: [String: JSONValue] = ["clip_id": .string(String(voice.id.uuidString.prefix(8))), "start": 0.2, "alone": true]
    _ = await ask(.getTimeline, ["changes": true])
    let version = await ask(.editClip, slide)["before_round_version"]?["id"]?.stringValue ?? ""
    let drifted = await ask(.getTimeline, ["changes": true])
    checks.require(ready(drifted).map { $0["kind"]?.stringValue } == ["resync"],
                   "the voice slid 0.2 s late is offered back in step (\(drifted["changes"]?.encodedString().prefix(300) ?? "nil"))")
    let applied = await ask(.editClips, ["apply_fixes": .string(drifted["changes"]?["fixes"]?["revision"]?.stringValue ?? "")])
    checks.require(applied["fixed"]?.arrayValue?.count == 1 && abs(at) < 1e-6, "full access applies the resync (\(at))")
    // Codex CXRCPT10 finding 1: the version saved before the fixes holds the drift; read since it, the pair is in step.
    let sinceFixes = await ask(.getTimeline, ["changes": true, "since": .string(applied["before_fixes_version"]?.stringValue ?? "")])
    checks.require(shown(sinceFixes).map { $0.ready.isEmpty && $0.sync.isEmpty } == true,
                   "read since the version before the fixes: in step, nothing offered back (\(sinceFixes.encodedString().prefix(300)))")
    let fixed = await ask(.getTimeline, ["changes": true])
    checks.require(shown(fixed).map { $0.ready.isEmpty && $0.sync.isEmpty } == true,
                   "read after the resync: in step, nothing offered back (\(fixed["changes"]?.encodedString().prefix(400) ?? "nil"))")
    _ = await ask(.undo, ["steps": 1])   // the fix taken back: out of step again
    let undone = await ask(.getTimeline, ["changes": true])
    checks.require(abs(at - 0.2) < 1e-6 && ready(undone).first?["to"]?.doubleValue.map { abs($0) < 1e-6 } == true,
                   "the fix undone: out of step again, offered back to 0 s (\(ready(undone)))")
    _ = await ask(.undo, ["steps": 1])   // the slide itself undone instead of fixed
    let unslid = await ask(.getTimeline, ["changes": true])
    checks.require(abs(at) < 1e-6 && shown(unslid).map { $0.ready.isEmpty && $0.sync.isEmpty } == true,
                   "the slide undone: in step, nothing offered (\(unslid["changes"]?.encodedString().prefix(400) ?? "nil"))")
    // SkyCut restarted (no rolling baseline: another document generation stands for it), the AI reads since the round's start
    // and applies that read's resync: the apply's own change takes the baseline at the drift, the pair noted with it.
    _ = await ask(.editClip, slide)
    project.invalidateDocumentGeneration()
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    let since = await ask(.getTimeline, ["changes": true, "since": .string(version)])
    _ = await ask(.editClips, ["apply_fixes": .string(since["changes"]?["fixes"]?["revision"]?.stringValue ?? "")])
    let restarted = await ask(.getTimeline, ["changes": true])
    checks.require(!version.isEmpty && abs(at) < 1e-6 && shown(restarted).map { $0.ready.isEmpty && $0.sync.isEmpty } == true,
                   "a since read's resync applied, then read: in step (\(restarted["changes"]?.encodedString().prefix(400) ?? "nil"))")
    // Codex CXRCPT10 finding 1, the popover: the round ends at the drift, the fix applied begins the next one, whose starting
    // version holds the drift; the popover's read since it finds the pair in step and nothing to fix.
    _ = await ask(.editClip, slide)
    let again = await ask(.getTimeline, ["changes": true])
    let round = AISession.shared.round(for: project)
    round.finishRound()
    _ = await ask(.editClips, ["apply_fixes": .string(again["changes"]?["fixes"]?["revision"]?.stringValue ?? "")])
    let popover = try await EditReceiptTool.read(project, since: round.beforeVersion ?? "", reader: .popover)?.outcome.receipt
    checks.require(abs(at) < 1e-6 && popover?.sync.isEmpty == true && popover?.fixes?.ready.isEmpty == true,
                   "the popover's read since a round begun at the drift: in step, nothing to fix (\(String(describing: popover?.summary)))")
}

/// Codex CXRCPT11: the voice sped to 2x, slid 0.2 s and back to 1x, each read, then the three edits undone (the timeline as it
/// began). Its offset was known only at 2x, so the 0.2 s the read before held is no target: no resync is offered.
@MainActor
private func checkSpeedChangeUndone(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("fixes-back-speed")
    let group = UUID()
    var picture = media.talkClip()
    picture.linkGroup = group
    var voice = EditClip(sourceURL: media.work.appendingPathComponent("talk.wav"), isAudioOnly: true, sourceDuration: 8, timelineStart: 0)
    voice.linkGroup = group
    var start = TimelineState()
    start.mainClips = [picture]
    start.audioTracks = [EditLane(clips: [voice])]
    let project = try makeProject("Speed.skycut", in: folder, state: start)
    let session = "edit-receipt-fixes-back-speed-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let ask = caller(project, session: session)
    _ = await ask(.getTimeline, ["changes": true])
    let edits: [[String: JSONValue]] = [["speed": 2.0], ["start": 0.2], ["speed": 1.0]]
    for change in edits {
        _ = await ask(.editClip, change.merging(["clip_id": .string(String(voice.id.uuidString.prefix(8))), "alone": true]) { $1 })
        _ = await ask(.getTimeline, ["changes": true])
    }
    _ = await ask(.undo, ["steps": 3])
    let restored = await ask(.getTimeline, ["changes": true])
    let now = project.state.audioTracks[0].clips[0]
    checks.require(abs(now.timelineStart) < 1e-6 && now.speed == 1
                   && shown(restored).map { !$0.ready.contains { $0["kind"]?.stringValue == "resync" } } == true,
                   "a speed change and a slide undone: no resync to the drift the read before held (\(restored["changes"]?["fixes"]?.encodedString().prefix(300) ?? "nil"))")
}

/// The take cut inside a loud burst with no words known for it (a folder without a word index): no cut to move, a click fade.
@MainActor
private func checkClickFadeNotOfferedBack(_ checks: Checks, media: Media) async throws {
    let folder = media.work.appendingPathComponent("fixes-back-click", isDirectory: true)
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("Click.skycut", in: folder, state: start)
    let session = "edit-receipt-fixes-back-click-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let ask = caller(project, session: session)
    _ = await ask(.getTimeline, ["changes": true])
    _ = await ask(.editClip, ["clip_id": .string(String(project.state.mainClips[0].id.uuidString.prefix(8))), "source_out": 7.3])
    let cut = await ask(.getTimeline, ["changes": true])
    checks.require(ready(cut).map { $0["kind"]?.stringValue } == ["click_fade"],
                   "a loud hard cut is offered a click fade (\(cut["changes"]?["fixes"]?.encodedString().prefix(300) ?? "nil"))")
    let applied = await ask(.editClips, ["apply_fixes": .string(cut["changes"]?["fixes"]?["revision"]?.stringValue ?? "")])
    checks.require(applied["fixed"]?.arrayValue?.count == 1 && project.state.mainClips[0].fadeOutDuration > 0,
                   "full access applies the fade (\(applied.encodedString().prefix(200)))")
    let faded = await ask(.getTimeline, ["changes": true])
    // The faded edge is a cut of its own again (its edge changed), now with no click hint.
    checks.require(shown(faded).map { read in
        read.ready.isEmpty && !read.cuts.isEmpty && !read.cuts.contains { $0["click_hint"].map { $0 != .null } ?? false }
    } == true,
                   "read after the fade: no click hint, nothing offered back (\(faded["changes"]?.encodedString().prefix(400) ?? "nil"))")
}
