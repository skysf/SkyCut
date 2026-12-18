import AVFoundation
import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// The AI's parameters through the real tools (docs/plans/2026-12-18-code-shots.md, sections 6.2 and 7.1): set_motion range draws part
// of a shot and answers what it drew and kept, with its moments; a refused range answers one reason and the whole shot as the next step,
// changing nothing; set_motion ties is a plain edit (changed, one undo step) that refuses an item that can't follow and goes alone;
// add_clips follow lands a sound on the moment and ties it there. Review (2026-12-19): follow refuses insert, a separated picture sound
// and a picture bound for V1; a file with no hit lands its start; a shot drawn in parts goes on the clipboard as version 2; a stored
// recipe that can't be read is never digested.

@MainActor func runMotionShotAIChecks(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    let placed = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0", "seed": 2.0]), at: 14, project: project)
    let ids = AIShortIDs(state: project.state)
    let shotID = ids.short(placed.clip.id)
    fixture.resetUndo()
    let part = try await fixture.completed(try await fixture.call([
        "clip_id": .string(shotID), "parameters": ["late": "#ffbf00", "from": 0.5], "range": [0.5, 1.0]]))
    motionRequire(!part.failed && part.payload["part"]?["kept_byte_for_byte"]?.boolValue == true
                    && part.payload["moments"]?.arrayValue?.first?["name"]?.stringValue == "land",
                  "set_motion range draws part of the shot and says what it kept, with its moments: \(part.payload)")
    let whole = try await fixture.call(["clip_id": .string(shotID), "parameters": ["late": "#000000"], "range": [0, 1]])
    motionRequire(whole.isError && whole.payload["reason"]?.stringValue == "range_whole" && whole.payload["next_step"]?.stringValue?.contains("without range") == true,
                  "a refused range answers one reason and the whole shot as the next step: \(whole.payload)")
    let beside = try? await fixture.call(["clip_id": .string(shotID), "page": "<p>", "range": [0.2, 0.4], "duration": 2])
    motionRequire(beside == nil || beside?.isError == true, "range beside duration is refused before anything renders")

    var title = TextOverlay(text: "HIT", timelineStart: 20, duration: 1, row: 2)
    title.momentTie = nil
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.textOverlays.append(title) } }
    let titleID = AIShortIDs(state: project.state).short(title.id)
    fixture.resetUndo()
    let tied = try await fixture.call(["clip_id": .string(shotID), "ties": [.string("\(titleID):land")]])
    let tie = project.state.textOverlays.first { $0.id == title.id }?.momentTie
    motionRequire(!tied.isError && tied.payload["changed"]?.boolValue == true && tie?.shot == placed.clip.id && tie?.moment == "land"
                    && project.ownUndoManager.canUndo,
                  "set_motion ties ties the title where it is, as a plain edit with one undo step: \(tied.payload)")
    let refused = try await fixture.call(["clip_id": .string(shotID), "ties": [.string("\(shotID):land")]])
    motionRequire(refused.isError && refused.payload["reason"]?.stringValue == "not_tieable", "a code shot can't follow a moment: \(refused.payload)")
    let alone = try? await fixture.call(["clip_id": .string(shotID), "ties": [.string("\(titleID):")], "page": "<p>"])
    motionRequire(alone == nil || alone?.isError == true, "ties goes alone")

    let shot = project.state.clip(with: placed.clip.id)!
    let moment = TimelineLinkage.Piece(shot).time(atSource: 0.75)
    let added = try await AICallContext.$current.withValue(fixture.context) {
        try await AITimelineTools.addClips(AIToolArguments(["clips": [["sound_effect": ["preset": "whoosh"], "follow": .string("\(shotID).land")]]]), project)
    }
    let whoosh = project.state.allClips.first { $0.momentTie?.shot == placed.clip.id && $0.isAudioOnly }
    // The effect's own peak, as the answer places it (from the synth's hit, not from the tie): on the moment (Codex CXSHOTS4 C13).
    let peak = added.payload["added"]?.arrayValue?.first?["hit_at"]?.doubleValue
    motionRequire(!added.isError && whoosh?.momentTie?.moment == "land" && peak.map { abs($0 - moment) < 0.002 } == true,
                  "add_clips follow lands the effect's hit on the moment and ties it there: \(added.payload)")
    try await runMotionFollowEdges(fixture, shot: placed.clip.id, moment: moment)
}

/// follow's refusals and landing, the clipboard's version for a shot drawn in parts, a stored recipe that can't be read.
@MainActor private func runMotionFollowEdges(_ fixture: MotionFixture, shot: UUID, moment: Double) async throws {
    let project = fixture.project, shotID = AIShortIDs(state: project.state).short(shot)
    AIReadGrants.shared.remember([fixture.root])
    let movie = project.state.clip(with: shot)!.sourceURL
    func add(_ item: [String: JSONValue], insert: Bool = false) async -> AIToolResult? {
        var args: [String: JSONValue] = ["clips": [.object(item)]]
        if insert { args["insert"] = true }
        return try? await AICallContext.$current.withValue(fixture.context) { try await AITimelineTools.addClips(AIToolArguments(.object(args)), project) }
    }
    let follow = JSONValue.string("\(shotID).land"), before = project.state
    let insert = await add(["sound_effect": ["preset": "pop"], "follow": follow], insert: true)
    let separate = await add(["file": .string(movie.path), "sound": "separate", "track": "V2", "follow": follow])
    let onV1 = await add(["file": .string(movie.path), "follow": follow])
    motionRequire([insert, separate, onV1].allSatisfy { $0 == nil || $0?.isError == true } && project.state == before,
                  "follow is refused with insert, beside a separated picture sound and for a picture bound for V1; nothing changed")

    // A sound file with no known hit: its start lands on the moment (its loudest instant is at 0.5 s and is not what lands).
    let click = fixture.root.appendingPathComponent("click.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
    buffer.frameLength = 44_100
    for i in 0..<44_100 { buffer.floatChannelData![0][i] = (22_050..<22_300).contains(i) ? 0.9 : 0 }
    try AVAudioFile(forWriting: click, settings: format.settings).write(from: buffer)
    let placed = await add(["file": .string(click.path), "follow": follow])
    let landed = project.state.allClips.first { $0.sourceURL.standardizedFileURL == click.standardizedFileURL }
    motionRequire(placed?.isError == false && landed.map { abs($0.timelineStart - moment) < 0.001 && abs(($0.momentTie?.anchor ?? -1) - $0.sourceStart) < 1e-9 } == true,
                  "a file with no hit follows with its start on the moment, tied there: \(String(describing: placed?.payload))")

    // A shot drawn in parts goes on the clipboard as version 2 (an older SkyCut pastes nothing rather than drop its recipe); a plain one 1.
    let copied = TimelineClipboardPayload(copying: project.state, clips: [shot], shapes: [], texts: [], cues: [], filters: [])
    let plain = landed.flatMap { TimelineClipboardPayload(copying: project.state, clips: [$0.id], shapes: [], texts: [], cues: [], filters: []) }
    let back = copied?.encoded().flatMap(TimelineClipboardPayload.decoded(from:))
    motionRequire(project.state.clip(with: shot)?.webMotion?.parts != nil && copied?.version == 2 && plain?.version == 1
                    && back?.clips.first?.clip.webMotion?.parts != nil,
                  "a shot drawn in parts is copied as clipboard version 2 and reads back with its recipe; a plain clip as version 1")

    // A stored recipe whose part ends before it starts is left as it is, never digested (it used to trap).
    guard let result = WebMotionReceipts.hit(movie), var record = project.state.clip(with: shot)?.webMotion, var parts = record.parts else {
        return motionRequire(false, "the shot drawn in parts has its receipt and recipe")
    }
    parts.parts[0].start = 5
    parts.parts[0].end = 2
    record.parts = parts
    motionRequire(WebMotionCache.recording(result, in: record).parts == parts, "a recipe that can't be read is kept as it is, never digested")

    // Codex CXSHOTS4 C11: the moment trimmed out of the shot while the effect was made: refused with its reason, nothing added.
    let length = project.state.clip(with: shot)?.sourceDuration ?? 1
    AIClipFollow.beforeCommitForChecks = {
        AIClipFollow.beforeCommitForChecks = nil
        project.applyDocumentRepair { $0.update(shot) { $0.sourceDuration = 0.5 } }
    }
    defer {
        AIClipFollow.beforeCommitForChecks = nil
        project.applyDocumentRepair { $0.update(shot) { $0.sourceDuration = length } }
    }
    let clips = project.state.allClips.count
    var reason: String?
    do {
        _ = try await AICallContext.$current.withValue(fixture.context) {
            try await AITimelineTools.addClips(AIToolArguments(["clips": [["sound_effect": ["preset": "tick"], "follow": follow]]]), project)
        }
    } catch let error as AIToolError { reason = error.details["reason"]?.stringValue }
    motionRequire(reason == "moment_not_shown" && project.state.allClips.count == clips,
                  "a moment trimmed out while the effect was made: follow is refused (\(reason ?? "not refused")), nothing added")
}
