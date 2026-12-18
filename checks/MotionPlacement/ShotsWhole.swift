import Foundation
import SrtFlowCore
import SrtFlowMCPKit
import SrtFlowWebMotionKit
@testable import SrtFlow

// Codex CXSHOTS4 through the real tools, each red without its fix: an explicit whole render (set_motion with only clip_id) draws a
// movie from before code shots once so its receipt binds it, after which the part render it was refused works (C6), and drops a
// composite's recipe while a move keeps it; `unchanged` only for a movie taken as it was; a range keeps a V1 shot in its slot (C10);
// a Save As during a range render commits nothing (C1); a request asked for in a call never takes a cached result that read malformed
// moments as none (C4); a tie past a day is refused (C12); the registry installs the inferred voice rule (C7); a malformed range is
// refused, a clipped one says what was drawn, and the new parameters' refusals carry a reason and a next step.

@MainActor func runMotionShotWholeChecks(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    let placed = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0", "seed": 7.0]), at: 30, project: project)
    let shotID = AIShortIDs(state: project.state).short(placed.clip.id)
    let movie = placed.clip.sourceURL, receipt = WebMotionReceipts.url(beside: movie)
    // A movie from before code shots: its receipt names no hash, no file and no moments.
    guard var legacy = WebMotionReceipts.read(beside: movie) else { return motionRequire(false, "the shot has a receipt") }
    (legacy.movieSHA256, legacy.movieBytes, legacy.movieFile, legacy.moments) = (nil, nil, nil, nil)
    try JSONEncoder().encode(legacy).write(to: receipt)
    let part: [String: JSONValue] = ["clip_id": .string(shotID), "parameters": ["late": "#ffbf00", "from": 0.5], "range": [0.5, 1.0]]
    let refused = try await fixture.completed(try await fixture.call(part))
    motionRequire(refused.failed && refused.payload["reason"]?.stringValue == "receipt_unbound"
                    && refused.payload["next_step"]?.stringValue?.contains("only its clip_id") == true,
                  "a range over a movie from before code shots is refused, the next step a render of the shot as it is: \(refused.payload)")
    let once = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID)]))
    motionRequire(!once.failed && once.payload["unchanged"] == nil && WebMotionReceipts.read(beside: movie).map(WebMotionReceipts.complete) == true,
                  "set_motion with only its clip_id draws it once as it is and binds its receipt, never unchanged: \(once.payload)")
    let drawn = try await fixture.completed(try await fixture.call(part))
    motionRequire(!drawn.failed && project.state.clip(with: placed.clip.id)?.webMotion?.parts != nil,
                  "…and then the part render works: \(drawn.payload)")
    let again = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID)]))
    motionRequire(!again.failed && project.state.clip(with: placed.clip.id)?.webMotion?.parts == nil,
                  "set_motion with only the clip_id of a shot drawn in parts draws it whole: the recipe goes: \(again.payload)")
    _ = try await fixture.completed(try await fixture.call(part))
    _ = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID), "at": 31]))
    motionRequire(project.state.clip(with: placed.clip.id)?.webMotion?.parts != nil && project.state.clip(with: placed.clip.id)?.timelineStart == 31,
                  "a call that only moves the shot keeps its recipe")
    // A movie rendered again where it was (its file gone): drawn again, never unchanged.
    let whole = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID)]))
    let now = project.state.clip(with: placed.clip.id)!
    try? FileManager.default.removeItem(at: now.sourceURL)
    try? FileManager.default.removeItem(at: WebMotionReceipts.url(beside: now.sourceURL))
    let redrawn = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID)]))
    motionRequire(!whole.failed && !redrawn.failed && redrawn.payload["unchanged"] == nil && project.state.clip(with: placed.clip.id)?.sourceURL == now.sourceURL,
                  "a shot drawn again at the same place is never called unchanged: \(redrawn.payload)")
    let kept = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID)]))
    motionRequire(kept.payload["unchanged"]?.boolValue == true, "…while one taken as it was is: \(kept.payload)")
    // The rule itself: the same clip and lane, but drawn again (no cache hit), is not unchanged.
    var (drawnAgain, taken) = (placed, placed)
    (drawnAgain.rendered.cacheHit, taken.rendered.cacheHit) = (false, true)
    let lane = WebMotionSourceLane.capture(placed.clip.id, in: project.state)
    motionRequire(!AIMotionTool.unchanged(drawnAgain, expected: placed.clip, lane: lane, now: lane)
                    && AIMotionTool.unchanged(taken, expected: placed.clip, lane: lane, now: lane),
                  "unchanged needs the movie taken as it was: the same clip drawn again is a change")
    try await keepsV1Slot(fixture, shot: placed.clip.id)
    try await savedAsMidRange(fixture, shot: placed.clip.id)
    try await strictNeverCached(fixture)
    try await requestRefusals(fixture, shot: placed.clip.id)
}

/// A range over a shot on V1 leaves it in its slot: V1 isn't repacked, no upper track gets it (C10).
@MainActor private func keepsV1Slot(_ fixture: MotionFixture, shot: UUID) async throws {
    let project = fixture.project
    project.applyDocumentRepair { state in
        guard let clip = state.clip(with: shot) else { return }
        state.remove(shot)
        var moved = clip
        moved.timelineStart = state.mainClips.last.map(\.timelineEnd) ?? 0
        state.mainClips.append(moved)
    }
    let before = project.state, index = before.mainClips.firstIndex { $0.id == shot }
    let id = AIShortIDs(state: before).short(shot)
    let answer = try await fixture.completed(try await fixture.call(["clip_id": .string(id), "parameters": ["late": "#11ddee", "from": 0.25],
                                                                     "range": [0.25, 1.0]]))
    let after = project.state
    motionRequire(!answer.failed && after.mainClips.firstIndex { $0.id == shot } == index
                    && after.mainClips.map(\.timelineStart) == before.mainClips.map(\.timelineStart)
                    && after.overlayTracks.flatMap(\.clips).count == before.overlayTracks.flatMap(\.clips).count,
                  "a range over a shot on V1 keeps it in its slot on V1: \(answer.payload)")
}

/// A Save As while part of a shot renders: the clip's movie is another file at the commit, so nothing is committed (C1).
@MainActor private func savedAsMidRange(_ fixture: MotionFixture, shot: UUID) async throws {
    let project = fixture.project
    guard let clip = project.state.clip(with: shot) else { return motionRequire(false, "the shot is there") }
    let moved = fixture.root.appendingPathComponent("saved-mid-range/Moved.skycut")
    WebMotionActions.beforeFolderCheckForChecks = { project in
        WebMotionActions.beforeFolderCheckForChecks = nil
        motionRequire(project.saveDocument(as: moved), "the Save As during the range is written")
    }
    defer { WebMotionActions.beforeFolderCheckForChecks = nil }
    // The frames before 0.25 s draw as they do (the shot turns at 0.25 s already): only the Save As can stop this range.
    let request = ShotPage.revised(clip, ["late": "#aa22bb", "from": 0.25])
    do {
        _ = try await WebMotionActions.place(record: request, replacing: shot, range: 0.25...1.0, project: project)
        motionRequire(false, "a range whose kept movie was copied away meanwhile is not committed")
    } catch {
        motionRequire(project.state.clip(with: shot)?.webMotion?.parametersJSON == clip.webMotion?.parametersJSON
                        && "\(error)".contains("changed during rendering"),
                      "a range whose kept movie was copied away meanwhile commits nothing: \(error)")
    }
}

/// A page whose moments are malformed, rendered by recovery (read as none), never satisfies a call that asked for it (C4).
@MainActor private func strictNeverCached(_ fixture: MotionFixture) async throws {
    var record = ShotPage.record(fixture, ["late": "#334455"], page: ShotPage.page.replacingOccurrences(of: "moments:{land:0.75}", with: "moments:'land'"))
    record.name = "Malformed"
    let directory = WebMotionActions.cacheDirectory(for: fixture.project)
    let lenient = try await WebMotionCache.render(record, directory: directory)
    motionRequire(lenient.result.readMomentsAsNone, "a render not asked for reads malformed moments as none, with a warning")
    do {
        _ = try await WebMotionCache.render(record, directory: directory, strict: true)
        motionRequire(false, "a render asked for in a call never takes that cached movie")
    } catch {
        motionRequire("\(error)".contains("moments") || "\(error)".contains("frame"), "…it renders and fails the malformed moments: \(error)")
    }
}

/// The new parameters' refusals: a malformed range, a clipped one, a tie past a day, the registry's voice rule.
@MainActor private func requestRefusals(_ fixture: MotionFixture, shot: UUID) async throws {
    let project = fixture.project, id = AIShortIDs(state: project.state).short(shot)
    func reason(_ values: [String: JSONValue]) async -> (String?, String?) {
        do {
            let answer = try await fixture.completed(try await fixture.call(values))
            return (answer.payload["reason"]?.stringValue, answer.payload["next_step"]?.stringValue)
        } catch let error as AIToolError {
            return (error.details["reason"]?.stringValue, error.details["next_step"]?.stringValue)
        } catch { return (nil, nil) }
    }
    let malformed = await reason(["clip_id": .string(id), "parameters": ["late": "#010203"], "range": [0.2, "x", 0.6]])
    motionRequire(malformed.0 == "range_invalid" && malformed.1 != nil, "a range with an entry that isn't a number is refused, not dropped: \(malformed)")
    let alone = await reason(["clip_id": .string(id), "ties": ["a1:land"], "page": "<p>"])
    motionRequire(alone.0 == "ties_with_other" && alone.1 != nil, "ties beside a render is refused with a reason and a next step: \(alone)")
    let clipped = try await fixture.completed(try await fixture.call(["clip_id": .string(id), "parameters": ["late": "#0a0b0c", "from": 0.25],
                                                                      "range": [0.25, 3]]))
    motionRequire(clipped.payload["range"]?["requested"]?.arrayValue?.last?.doubleValue == 3 && clipped.payload["range"]?["applied"]?.arrayValue?.last?.doubleValue == 1,
                  "a range past the shot's end says what was asked and what was drawn: \(clipped.payload)")
    let far = TextOverlay(text: "FAR", timelineStart: 90_000, duration: 1, row: 3)
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.textOverlays.append(far) } }
    do {
        _ = try AIMotionTies.tie(far.id, to: "land", of: project.state.clip(with: shot)!, in: project.state)
        motionRequire(false, "a tie more than a day from its moment is refused")
    } catch let refusal as AIMotionTies.Refusal {
        motionRequire(refusal.reason == "too_far", "a tie more than a day from its moment is refused (\(refusal.reason))")
    }
    let narration = EditClip(sourceURL: URL(fileURLWithPath: "/tmp/p/Voiceovers/line.wav"), isAudioOnly: true, sourceDuration: 1)
    motionRequire(TimelineMomentFollow.inferredVoice?(narration) == true, "the open projects' registry installs the inferred voice rule")
}
