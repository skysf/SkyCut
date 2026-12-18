import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// A draft begun before the AI changed its cue or marker note, still open (Codex CXRCPT6 finding 3): settling it would drop it
// (its baseline no longer matches). Where the round's starting point or the version puts back the text it began on, undo
// round=true, the banner's Undo This Round and going back go ahead and the draft commits right after, as the person's own undo
// step (Codex CXRCPT8 finding 2: left pending, an undo before the field ended made the autosave drop it): an undo and the
// autosave then drop nothing, a redo returns the typing, and undo and redo run in order. Where they don't (the AI changed the
// cue before the draft began too), all three refuse, saying the person is typing, and keep the draft as it is; the words tell
// the AI to wait and the person to copy their text first (Codex CXRCPT8 finding 3). The fields resign as the cell being typed
// in does: committing its draft as it loses focus (so a kept draft's field must not resign).
@MainActor
func runTypingOverAChangeChecks(_ checks: Checks, project: VideoEditProject, cue: UUID,
                                call: (MCPToolName, [String: JSONValue]) async -> JSONValue) async throws {
    let round = AISession.shared.round(for: project)
    let resign = VideoEditProject.resignFields
    defer { VideoEditProject.resignFields = resign }
    VideoEditProject.resignFields = { project in
        project.commitSubtitleDraft()
        project.commitMarkerDraft()
    }
    func text() -> String? { project.state.subtitleCue(cue)?.text }
    func goingBack(to version: String?) async -> String {
        do {
            _ = try await AIProjectTools.undo(AIToolArguments(["version": .string(version ?? "")]), project)
            return "went back"
        } catch {
            return (error as? AIToolError)?.message ?? "\(error)"
        }
    }
    /// The person types `typed` in the cue, then a new round's AI changes it: the text the draft began on.
    func typeOver(_ typed: String, then changed: String) -> String? {
        round.finishRound()
        project.beginSubtitleDraft(cueID: cue)
        project.updateSubtitleDraft(cueID: cue, text: typed)
        let began = project.subtitleDraft?.baseline
        _ = aiEdit(project) { $0.subtitle?.cues[0].text = changed }
        return began
    }
    /// Gone back to `began` (what the AI `changed`), the typing committed at once; then undo steps=1 and the autosave drop
    /// nothing (the undo takes the typing back, a redo returns it), and undo and redo run in order.
    func survives(_ typed: String, began: String?, changed: String, read: () -> String?, pending: () -> Bool) async -> Bool {
        let committed = read() == typed && !pending()
        _ = await call(.undo, ["steps": 1])
        let undone = read() == began
        project.flushAutosave()
        let saved = read() == began && !pending()
        let manager = project.effectiveUndoManager
        manager?.redo()
        let redone = read() == typed
        manager?.undo()
        manager?.undo()
        let inOrder = read() == changed
        manager?.redo()
        manager?.redo()
        return committed && undone && saved && redone && inOrder && read() == typed
    }
    func subtitle(_ typed: String, _ began: String?, _ changed: String) async -> Bool {
        await survives(typed, began: began, changed: changed, read: text, pending: { project.subtitleDraft != nil })
    }

    let began = typeOver("Typed over a change", then: "Changed by the AI meanwhile")
    let undone = await call(.undo, ["round": true])
    let landed = await subtitle("Typed over a change", began, "Changed by the AI meanwhile")
    checks.require(undone["isError"]?.boolValue != true && landed,
                   "a draft begun before the AI changed its cue: undo round=true puts the cue back and the draft commits at once, "
                   + "its own step (\(text() ?? "nil"), \(undone.encodedString().prefix(120)))")
    let beganAgain = typeOver("Typed over another change", then: "Changed by the AI again meanwhile")
    let banner = round.undoRound(project: project)
    let landedAgain = await subtitle("Typed over another change", beganAgain, "Changed by the AI again meanwhile")
    checks.require(banner && landedAgain, "the banner's Undo This Round the same (\(text() ?? "nil"))")
    let beganBefore = typeOver("Typed before going back over a change", then: "Changed before going back")
    let back = await goingBack(to: round.beforeVersion)
    let landedBack = await subtitle("Typed before going back over a change", beganBefore, "Changed before going back")
    checks.require(back == "went back" && landedBack, "going back to the version from before the change the same: \(back)")

    // The AI changed the cue before the draft began too: no going back puts back the text the draft began on.
    round.finishRound()
    _ = aiEdit(project) { $0.subtitle?.cues[0].text = "First AI change" }
    project.beginSubtitleDraft(cueID: cue)
    project.updateSubtitleDraft(cueID: cue, text: "Typed between two AI changes")
    _ = aiEdit(project) { $0.subtitle?.cues[0].text = "Second AI change" }
    func kept() -> Bool { project.subtitleDraft?.text == "Typed between two AI changes" && text() == "Second AI change" }
    let refused = await call(.undo, ["round": true])
    checks.require(refused["isError"]?.boolValue == true && refused.encodedString().contains("user_typing") && kept(),
                   "a draft no going back makes whole: undo round=true refuses and keeps it as it is "
                   + "(\(project.subtitleDraft?.text ?? "no draft"), \(refused.encodedString().prefix(120)))")
    checks.require(!round.undoRound(project: project) && round.undoRefusal(project, byAI: false) == .typing && kept(),
                   "the banner's Undo This Round refuses too and keeps the draft")
    let refusedBack = await goingBack(to: round.beforeVersion)
    checks.require(refusedBack.contains("typing") && kept(), "going back to a version refuses and keeps it: \(refusedBack)")
    // Nothing tells anyone to end the field, which drops this draft (Codex CXRCPT8 finding 3): the AI waits for the person, and
    // the banner tells the person to copy their text first, in every language.
    let waits = "Tell the user to copy what they typed before leaving the field, wait until they say it is safe, then try again."
    checks.require(refused.encodedString().contains(waits) && refusedBack.contains(waits), "the AI is told to wait: \(refusedBack)")
    let line = "This round can’t be undone while you are typing in something the AI changed since you began. Copy your text "
        + "before you leave the field: it isn’t kept when the AI changed the same line or note."
    for (language, copy) in [("en", "Copy your text"), ("zh-Hans", "请先复制"), ("es", "Copia tu texto")] {
        let table = (try? Data(contentsOf: URL(fileURLWithPath: "Sources/SrtFlow/Resources/\(language).lproj/Localizable.strings")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: String] }
        checks.require(table?[line]?.contains(copy) == true, "the banner's typing line says to copy the text first (\(language))")
    }
    project.discardSubtitleDraft()

    // A marker note begun before the AI changed it: undo round=true, and going back, put the note back and it commits at once.
    let marker = ClipMarker(sourceTime: 0.1, text: "Note before the round")
    let title = project.state.textOverlays[0].id
    _ = aiEdit(project) { $0.textOverlays[0].markers = [marker] }
    let ref = MarkerRef(owner: .text(title), markerID: marker.id)
    func note() -> String? { project.state.marker(ref)?.text }
    func noteSurvives(_ typed: String, _ began: String?, _ changed: String) async -> Bool {
        await survives(typed, began: began, changed: changed, read: note, pending: { project.markerDraft != nil })
    }
    round.finishRound()
    project.updateMarkerDraft(ref, text: "Note typed over a change")
    _ = aiEdit(project) { $0.textOverlays[0].markers[0].text = "Note changed by the AI" }
    let markerUndone = await call(.undo, ["round": true])
    let noteLanded = await noteSurvives("Note typed over a change", "Note before the round", "Note changed by the AI")
    checks.require(markerUndone["isError"]?.boolValue != true && noteLanded,
                   "a marker note begun before the AI changed it: undo round=true puts it back and the note commits at once "
                   + "(\(note() ?? "nil"), \(markerUndone.encodedString().prefix(120)))")
    round.finishRound()
    project.updateMarkerDraft(ref, text: "Note typed before going back")
    _ = aiEdit(project) { $0.textOverlays[0].markers[0].text = "Note changed before going back" }
    let noteBack = await goingBack(to: round.beforeVersion)
    let noteLandedBack = await noteSurvives("Note typed before going back", "Note typed over a change", "Note changed before going back")
    checks.require(noteBack == "went back" && noteLandedBack, "going back the same for a marker note (\(note() ?? "nil"), \(noteBack))")
}
