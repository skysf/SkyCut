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
    // Another clip shows the same movie (a copy): the upgrade below must leave it its file (CXSHOTS6 R1).
    guard var twin = ClipboardIdentity.renewed(placed.clip) else { return motionRequire(false, "a copy of the clip") }
    twin.timelineStart = 34
    project.applyDocumentRepair { $0.overlayTracks.append(EditLane(clips: [twin])) }
    let bytes = try Data(contentsOf: movie), legacyReceipt = try Data(contentsOf: receipt)
    let once = try await fixture.completed(try await fixture.call(["clip_id": .string(shotID)]))
    let upgraded = project.state.clip(with: placed.clip.id)!
    motionRequire(!once.failed && once.payload["unchanged"] == nil && WebMotionReceipts.read(beside: upgraded.sourceURL).map(WebMotionReceipts.complete) == true,
                  "set_motion with only its clip_id draws it once as it is and binds its receipt, never unchanged: \(once.payload)")
    motionRequire(upgraded.sourceURL != movie && (try? Data(contentsOf: movie)) == bytes && (try? Data(contentsOf: receipt)) == legacyReceipt
                    && project.state.clip(with: twin.id)?.sourceURL == movie,
                  "…under a name of its own: the movie from before stays byte for byte for the clip that still shows it (CXSHOTS6 R1)")
    // Its own movie gone (cleaned up): drawn again under its own name with its moments. The movie from before, still there under the first
    // name, knows none, so it never stands in for it (every tie to them would stop following).
    let own = upgraded.sourceURL, folder = own.deletingLastPathComponent()
    for file in [own, WebMotionReceipts.url(beside: own)] { try FileManager.default.removeItem(at: file) }
    if let record = upgraded.webMotion {
        let found = await WebMotionCache.existing(record, directory: folder)
        let back = try await WebMotionCache.render(record, directory: folder, policy: .recorded)
        motionRequire(found == nil && back.file == own && back.record.provenance?.moments?.isEmpty == false,
                      "…and its own movie gone, it is drawn again with its moments, never given the movie from before: "
                          + "\(String(describing: found?.file.lastPathComponent)) \(back.file.lastPathComponent) \(String(describing: back.record.provenance?.moments))")
    }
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
    motionRequire(whole.payload["note"]?.stringValue?.contains("reused") == true,
                  "a whole render taken from the cache says its newest page's movie was reused, not drawn now (CXSHOTS6 R9): \(whole.payload)")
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
    try await shownAsFile(fixture)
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
    // A shot drawn in parts takes a pair in a new folder only when each part draws there as it drew here (C4, a Save As meanwhile).
    if let clip = project.state.clip(with: shot), let parts = clip.webMotion?.parts, let result = WebMotionReceipts.hit(clip.sourceURL) {
        var other = result
        other.frameHashes = other.frameHashes.map { _ in String(repeating: "0", count: 64) }
        motionRequire(WebMotionActions.adoptable(result, as: result, parts: parts, strict: false, whole: false)
                        && !WebMotionActions.adoptable(other, as: result, parts: parts, strict: false, whole: false),
                      "a pair in a new folder stands for a shot drawn in parts only when each part draws as recorded")
    } else {
        motionRequire(false, "the shot on V1 is drawn in parts, with its receipt")
    }
    // The whole render the range's refusal recommends (only clip_id) keeps it there too: same length, no place named.
    let whole = try await fixture.completed(try await fixture.call(["clip_id": .string(id)]))
    motionRequire(!whole.failed && project.state.mainClips.firstIndex { $0.id == shot } == index
                    && project.state.mainClips.map(\.timelineStart) == before.mainClips.map(\.timelineStart),
                  "set_motion with only the clip_id of a shot on V1 keeps it in its slot: \(whole.payload)")
}

/// A Save As while part of a shot renders, and the clip taking the movie beside the new file (recovery's step after a Save As): the
/// clip's movie is another file at the commit, so nothing is committed (C1; the old guard compared only the name and the old path).
@MainActor private func savedAsMidRange(_ fixture: MotionFixture, shot: UUID) async throws {
    let project = fixture.project
    guard let clip = project.state.clip(with: shot) else { return motionRequire(false, "the shot is there") }
    let moved = fixture.root.appendingPathComponent("saved-mid-range/Moved.skycut")
    WebMotionActions.beforeFolderCheckForChecks = { project in
        WebMotionActions.beforeFolderCheckForChecks = nil
        motionRequire(project.saveDocument(as: moved), "the Save As during the range is written")
        let copy = WebMotionProjectFiles.directory(for: moved).appendingPathComponent(clip.sourceURL.lastPathComponent)
        project.applyDocumentRepair { $0.update(shot) { $0.sourceURL = copy } }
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

/// A movie from before code shots that a project also shows as an ordinary file, without any receipt: a range over it is refused, and the
/// next step it gives works: the shot is drawn under a name of its own (the file stays byte for byte), then the range (CXSHOTS6 R4).
@MainActor private func shownAsFile(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    let placed = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0", "seed": 9.0]), at: 40, project: project)
    let movie = placed.clip.sourceURL, id = AIShortIDs(state: project.state).short(placed.clip.id)
    try FileManager.default.removeItem(at: WebMotionReceipts.url(beside: movie))
    let mark = WebMotionProjectFiles.plainMark(beside: movie)
    try Data("plain".utf8).write(to: mark)
    defer { try? FileManager.default.removeItem(at: mark) }
    let bytes = try Data(contentsOf: movie)
    let part: [String: JSONValue] = ["clip_id": .string(id), "parameters": ["late": "#ffbf00", "from": 0.5], "range": [0.5, 1.0]]
    let refused = try await fixture.completed(try await fixture.call(part))
    let whole = try await fixture.completed(try await fixture.call(["clip_id": .string(id)]))
    let drawn = try await fixture.completed(try await fixture.call(part))
    motionRequire(refused.failed && refused.payload["next_step"]?.stringValue?.contains("only its clip_id") == true && !whole.failed && !drawn.failed
                    && (try? Data(contentsOf: movie)) == bytes,
                  "a movie shown as a file, without a receipt: the range's next step works, and the file stays as it is: \(whole.payload) \(drawn.payload)")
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
    } catch WebMotionRenderError.rejected(let result) {
        motionRequire(result.failure?.check == .frameEntry, "…it renders and fails the malformed moments at frame entry: \(String(describing: result.failure))")
    } catch {
        motionRequire(false, "…it renders and fails the malformed moments at frame entry: \(error)")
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
    let typed = [await reason(["clip_id": .string(id), "parameters": ["late": "#010203"], "range": "0.2"]),
                 await reason(["clip_id": .string(id), "ties": [3]]), await reason(["clip_id": "c999", "ties": ["a1:land"]])]
    motionRequire(typed.map(\.0) == ["range_invalid", "ties_invalid", "not_a_shot"] && typed.allSatisfy { $0.1 != nil },
                  "a range that isn't a list, a tie that isn't text and an unknown shot are refused with a reason and a next step: \(typed)")
    // An item tied to another shot: the next step given (untie it, then tie it here) works (CXSHOTS6 R4).
    let other = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0", "seed": 13.0]), at: 60, project: project).clip
    let moment = project.state.clip(with: shot).map { TimelineLinkage.Piece($0).time(atSource: 0.75) } ?? 0
    let label = TextOverlay(text: "TIED", timelineStart: moment, duration: 1, row: 4)
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.textOverlays.append(label) } }
    let text = AIShortIDs(state: project.state).short(label.id), there = AIShortIDs(state: project.state).short(other.id)
    _ = try await fixture.call(["clip_id": .string(there), "ties": [.string("\(text):land")]])
    let elsewhere = await reason(["clip_id": .string(id), "ties": [.string("\(text):land")]])
    let untied = try? await fixture.call(["clip_id": .string(id), "ties": [.string("\(text):")]])
    let tied = try? await fixture.call(["clip_id": .string(id), "ties": [.string("\(text):land")]])
    motionRequire(elsewhere.0 == "tied_elsewhere" && elsewhere.1?.contains("Untie it first") == true && untied?.isError == false && tied?.isError == false
                    && project.state.textOverlays.first { $0.id == label.id }?.momentTie?.shot == shot,
                  "an item tied to another shot: refused, and the next step it gives works: \(elsewhere)")
    let restored = await reason(["restore": true, "range": [0.2, 0.4]])
    motionRequire(restored.0 == "restore_with_other" && restored.1 != nil, "restore=true beside range is refused with a reason and a next step: \(restored)")
    // Off-grid ends: the answer gives the frames' own boundaries (frame 6 alone: 0.25 to 0.2917 s at 24 fps; CXSHOTS6 R9).
    let one = try await fixture.completed(try await fixture.call(["clip_id": .string(id), "parameters": ["late": "#11ddee"], "range": [0.25, 0.2501]]))
    let applied = one.payload["range"]?["applied"]?.arrayValue?.compactMap(\.doubleValue) ?? []
    motionRequire(!one.failed && applied.count == 2 && abs(applied[0] - 0.25) < 0.001 && abs(applied[1] - 7.0 / 24) < 0.001,
                  "a range between frames reports the frames it drew: \(one.payload)")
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
    project.applyDocumentRepair { $0.textOverlays.removeAll { $0.id == far.id } }
    let narration = EditClip(sourceURL: URL(fileURLWithPath: "/tmp/p/Voiceovers/line.wav"), isAudioOnly: true, sourceDuration: 1)
    motionRequire(TimelineMomentFollow.inferredVoice?(narration) == true, "the open projects' registry installs the inferred voice rule")
}
