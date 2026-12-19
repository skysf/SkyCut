import Foundation
import SrtFlowCore
@testable import SrtFlow

// Ties through the real App (docs/plans/2026-12-18-code-shots.md, section 6): a text tied to a shot's moment follows a re-render that
// moves the moment, in the same undo step as the re-render (one undo takes both back); with Linkage off it stays (the tie kept); a hand
// move off the moment unties it; a copy carries no tie.

@MainActor func runMotionShotTieChecks(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    /// One undo step, as every edit is (the fixture's undo manager groups by hand).
    func edit(_ change: (inout TimelineState) -> Void) { _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform(change) } }
    let placed = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0", "seed": 1.0]), at: 8, project: project)
    let shot = placed.clip
    let landAt = 8 + 0.75
    var title = TextOverlay(text: "LAND", timelineStart: landAt - 0.25, duration: 1, row: 3)
    title.momentTie = MomentTie(shot: shot.id, moment: "land", anchor: 0.25, offset: 0)
    edit { $0.textOverlays.append(title) }
    fixture.resetUndo()
    let moved = ShotPage.page.replacingOccurrences(of: "moments:{land:0.75}", with: "moments:{land:0.5}")
    var record = shot.webMotion!
    record.page = moved
    _ = try await WebMotionActions.place(record: record, replacing: shot.id, project: project)
    let text = project.state.textOverlays.first { $0.id == title.id }
    motionRequire(abs((text?.timelineStart ?? 0) - (8 + 0.5 - 0.25)) < 1e-6 && text?.momentTie != nil,
                  "a re-render that moves 'land' takes the tied title along: \(String(describing: text?.timelineStart))")
    project.ownUndoManager.undo()
    motionRequire(abs((project.state.textOverlays.first { $0.id == title.id }?.timelineStart ?? 0) - (landAt - 0.25)) < 1e-6
                    && project.state.clip(with: shot.id)?.webMotion?.page == shot.webMotion?.page,
                  "one undo step takes back the re-render and the title's move together")
    project.ownUndoManager.redo()
    project.linkageEnabled = false
    defer { project.linkageEnabled = true }
    var back = project.state.clip(with: shot.id)!.webMotion!
    back.page = ShotPage.page
    _ = try await WebMotionActions.place(record: back, replacing: shot.id, project: project)
    let stayed = project.state.textOverlays.first { $0.id == title.id }
    motionRequire(abs((stayed?.timelineStart ?? 0) - (8 + 0.5 - 0.25)) < 1e-6 && stayed?.momentTie != nil,
                  "with Linkage off the title stays where it was, still tied")
    project.linkageEnabled = true
    edit { $0.updateTextOverlay(title.id) { $0.timelineStart += 2 } }
    let handMoved = project.state.textOverlays.first { $0.id == title.id }
    motionRequire(handMoved != nil && handMoved?.momentTie == nil, "moving the tied title off its moment by hand unties it")
    edit { $0.updateTextOverlay(title.id) { $0.momentTie = title.momentTie } }
    let copied = TimelineClipboardPayload(copying: project.state, clips: [], shapes: [], texts: [title.id], cues: [], filters: [])
    motionRequire(copied?.texts.count == 1 && copied?.texts.first?.momentTie == nil, "a copy carries no tie")
}
