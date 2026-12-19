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
    // The effect's peak straight from the synth (never from the placement or its answer: a wrong hit there would agree with itself;
    // Codex CXSHOTS6 R8), on the placed clip: on the moment.
    let peak = try AISoundEffectRequest.parse(AIToolArguments(["sound_effect": ["preset": "whoosh"]]), index: 0).map { SoundEffectSynth.render($0.parameters).hitAt }
    let onMoment = whoosh.flatMap { clip in peak.map { abs(clip.timelineStart + ($0 - clip.sourceStart) / clip.speed - moment) < 0.002 } } == true
    motionRequire(!added.isError && whoosh?.momentTie?.moment == "land" && (peak ?? 0) > 0.01 && onMoment,
                  "add_clips follow lands the effect's hit on the moment and ties it there: peak \(String(describing: peak)) \(added.payload)")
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
    project.applyDocumentRepair { $0.update(shot) { $0.sourceDuration = length } }
    try await runMotionFollowLandings(fixture, shot: shot, click: click)
}

/// Codex CXSHOTS6 R6, R7: the landing worked out again right before the commit, and a tie the project couldn't keep refused; R8: a pair
/// adopted in a new folder gives the record its moments; a follow that isn't text is refused with a reason.
@MainActor private func runMotionFollowLandings(_ fixture: MotionFixture, shot: UUID, click: URL) async throws {
    let project = fixture.project, follow = "\(AIShortIDs(state: project.state).short(shot)).land"
    func add(_ item: [String: JSONValue]) async throws -> AIToolResult {
        try await AICallContext.$current.withValue(fixture.context) { try await AITimelineTools.addClips(AIToolArguments(["clips": [.object(item)]]), project) }
    }
    // While the file is read, the shot moves so 'land' is at 0.1 s: a hit at 0.5 s of the click lands there, its head trimmed at 0:00.
    let original = project.state.clip(with: shot)!
    AIClipFollow.beforeCommitForChecks = {
        AIClipFollow.beforeCommitForChecks = nil
        project.applyDocumentRepair { $0.update(shot) { ($0.timelineStart, $0.sourceStart, $0.sourceDuration) = (0, 0.65, 0.35) } }
    }
    let before = Set(project.state.allClips.map(\.id))
    let added = try await add(["file": .string(click.path), "hit": 0.5, "follow": .string(follow)])
    let clip = project.state.allClips.first { !before.contains($0.id) }
    let now = project.state.clip(with: shot).map { TimelineLinkage.Piece($0).time(atSource: 0.75) } ?? -1
    motionRequire(!added.isError && clip.map { abs($0.timelineStart) < 0.001 && abs($0.sourceStart - 0.4) < 0.001
                    && abs($0.timelineStart + (0.5 - $0.sourceStart) - now) < 0.001 && abs(($0.momentTie?.anchor ?? -1) - 0.5) < 0.001 } == true,
                  "a moment moved to 0.1 s while the file was read: the click's hit lands there, trimmed at 0:00 as hit_at does: \(String(describing: clip))")
    if let clip { project.applyDocumentRepair { $0.remove(clip.id) } }
    // The other way round: 'land' at 0.1 s when the call is read (the head trimmed for that), back where it was before the commit.
    AIClipFollow.beforeCommitForChecks = {
        AIClipFollow.beforeCommitForChecks = nil
        project.applyDocumentRepair { $0.update(shot) { $0 = original } }
    }
    let earlier = Set(project.state.allClips.map(\.id)), then = TimelineLinkage.Piece(original).time(atSource: 0.75)
    let again = try await add(["file": .string(click.path), "hit": 0.5, "follow": .string(follow)])
    let whole = project.state.allClips.first { !earlier.contains($0.id) }
    motionRequire(!again.isError && whole.map { abs($0.sourceStart) < 0.001 && abs($0.sourceDuration - 1) < 0.001 && abs($0.timelineStart - (then - 0.5)) < 0.001
                    && abs(($0.momentTie?.anchor ?? -1) - 0.5) < 0.001 } == true,
                  "a moment moved later while the file was read: the click lands there whole, the head trimmed for the early landing back: \(String(describing: whole))")
    if let whole { project.applyDocumentRepair { $0.remove(whole.id) } }
    var reason: String?
    do { _ = try await add(["file": .string(click.path), "follow": [.string(follow)]]) } catch let error as AIToolError { reason = error.details["reason"]?.stringValue }
    motionRequire(reason == "follow_invalid", "a follow that isn't text is refused with a reason: \(reason ?? "none")")
    // An anchor past a day (a very long recording): no tie the project couldn't read back, so nothing is added.
    var plan = AITimelineEdits.PlannedClip(clip: EditClip(sourceURL: click, isAudioOnly: true, sourceStart: 90_000, sourceDuration: 1), isAudio: true, target: nil)
    plan.start = now
    var plans = [plan], landings: [UUID: AIClipHit.Landing] = [:]
    let target = AIClipFollow.Target(shot: shot, moment: "land", at: now)
    var refused: String?
    do { _ = try AIClipFollow.land(&plans, &landings, [plan.clip.id: target], items: [plan.clip.id: 0], in: project.state) } catch let error as AIToolError {
        refused = error.details["reason"]?.stringValue
    }
    motionRequire(refused == "too_far", "a tie the project couldn't read back is refused: \(refused ?? "not refused")")
    // 'land' at 0.02 s by the commit and the hit at the click's end: almost nothing of it would be left, so nothing is added.
    var early = project.state
    early.update(shot) { ($0.timelineStart, $0.sourceStart, $0.sourceDuration) = (0, 0.73, 0.27) }
    let short = EditClip(sourceURL: click, isAudioOnly: true, sourceDuration: 1)
    (plans, landings, refused) = ([.init(clip: short, isAudio: true, target: nil, start: now - 1)], [short.id: .init(start: now - 1, sourceIn: 0, hit: 1, asked: nil)], nil)
    do { _ = try AIClipFollow.land(&plans, &landings, [short.id: target], items: [short.id: 0], in: early) } catch let error as AIToolError {
        refused = error.details["reason"]?.stringValue
    }
    motionRequire(refused == "moment_too_early", "a moment too early for the item by the commit is refused: \(refused ?? "not refused")")
    try await adoptionRefreshesTheRecord(fixture, shot: shot)
}

/// A render carried into its project's new folder that takes the pair there gives its clip that pair's facts in the record too.
@MainActor private func adoptionRefreshesTheRecord(_ fixture: MotionFixture, shot: UUID) async throws {
    let project = fixture.project
    guard let clip = project.state.clip(with: shot), let result = WebMotionReceipts.hit(clip.sourceURL), var record = clip.webMotion else {
        return motionRequire(false, "the shot has its pair")
    }
    let elsewhere = fixture.root.appendingPathComponent("adopt/SkyCut/Motion")
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    let copy = elsewhere.appendingPathComponent(clip.sourceURL.lastPathComponent)
    try FileManager.default.copyItem(at: clip.sourceURL, to: copy)
    // A render that knows no moments (one from before them): the pair in the project's folder has them.
    var unknown = result
    unknown.moments = nil
    record.provenance?.moments = nil
    let rendered = WebMotionCache.Rendered(record: record, file: copy, result: unknown, cacheHit: false)
    let info = try await MediaProbe.probe(url: copy, ffmpeg: nil).get()
    let (taken, _) = try await WebMotionActions.inCurrentFolder(rendered, info: info, project: project, generation: project.documentGeneration)
    motionRequire(taken.file == clip.sourceURL && taken.cacheHit && taken.record.provenance?.moments == clip.webMotion?.provenance?.moments
                    && taken.record.provenance?.moments?.isEmpty == false,
                  "a pair taken in the project's folder gives the record its moments: \(String(describing: taken.record.provenance?.moments))")
}
