import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// The AI's parameters through the real tools (docs/plans/2026-12-18-code-shots.md, sections 6.2 and 7.1): set_motion range draws part
// of a shot and answers what it drew and kept, with its moments; a refused range answers one reason and the whole shot as the next step,
// changing nothing; set_motion ties is a plain edit (changed, one undo step) that refuses an item that can't follow and goes alone;
// add_clips follow lands a sound on the moment and ties it there.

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
    motionRequire(!added.isError && whoosh != nil && abs(TimelineLinkage.Piece(whoosh!).time(atSource: whoosh!.momentTie!.anchor) - moment) < 0.001,
                  "add_clips follow lands the effect's hit on the moment and ties it there: \(added.payload)")
}
