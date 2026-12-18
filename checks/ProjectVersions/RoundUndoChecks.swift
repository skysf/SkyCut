import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// `undo round=true` through the real router, after the round ended (docs/bugfixes/2026-12-17-undo-round-after-round-ended.md):
// the router used to start a new round for the undo call itself, which replaced the round's snapshot and zeroed its change
// count, so the undo found "nothing from this round". Also: a second undo changes nothing, and a project whose document was
// replaced since keeps its new content; a hand edit after the round is refused (never with undo steps advice), by the AI's
// undo round=true and, since B139 (edit receipt PR 2), by the banner's Undo This Round too, while the round's own job landing
// later (AICallContext of that call, naming its round) is not (Codex CXRCPT2 A). A person's draft settled by an AI save, and
// an earlier round's job landing in a newer round, are not the round's own (Codex CXRCPT3 A); a draft typed over a change
// since it began is never dropped: going back that puts back its text leaves it to commit, else every round undo and going back
// refuse (Codex CXRCPT6 3). B139 itself (a hand edit or an earlier round's job inside the round, followed by an AI edit):
// RoundOriginChecks.swift.

@MainActor
func runRoundUndoChecks(_ checks: Checks, media: Media) async throws {
    let start = media.startingState()
    let project = try makeProject("RoundUndo.skycut", in: media.work.appendingPathComponent("round-undo"), state: start)
    let session = "round-undo-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "RoundUndoCheck")
    defer {
        AIProjectSessions.shared.release(project)
        close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundUndoCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    func failed(_ result: JSONValue) -> Bool { result["isError"]?.boolValue == true }

    // A round of two edits through the router, then 30 s without a call (finishRound is what the idle timer runs).
    let first = await call(.setText, ["text": "Round edit 1", "start": 1, "duration": 1])
    let second = await call(.setText, ["text": "Round edit 2", "start": 2, "duration": 1])
    let round = AISession.shared.round(for: project)
    checks.require(!failed(first) && !failed(second) && round.changeCount == 2 && project.state != start,
                   "a round of two edits through the router (\(first.encodedString().prefix(160)))")
    round.finishRound()
    checks.require(round.phase == .finished, "the round has ended")

    let undone = await call(.undo, ["round": true])
    checks.require(!failed(undone), "undo round=true after the round ended takes the round back (\(undone.encodedString().prefix(200)))")
    checks.require(project.state == start, "the project is where the round began")
    checks.require(round.changeCount == 0 && round.phase != .working, "the undo started no round and counted no change")

    let undoneState = project.state
    let again = await call(.undo, ["round": true])
    checks.require(failed(again) && project.state == undoneState, "a second undo round=true finds nothing and changes nothing")

    // A round, then the document is replaced (another file opened into the project): the round's snapshot is not this document's.
    _ = await call(.setText, ["text": "Before the switch", "start": 3, "duration": 1])
    round.finishRound()
    project.invalidateDocumentGeneration()
    let replaced = project.state
    let stale = await call(.undo, ["round": true])
    checks.require(failed(stale) && project.state == replaced, "after the document was replaced, undo round=true changes nothing")

    // A round, then the person edits by hand (CXRCPT1 finding 1): the snapshot would take that edit back too, so it is refused.
    let edited = try makeProject("RoundUndoEdited.skycut", in: media.work.appendingPathComponent("round-undo-edited"), state: start)
    AIProjectSessions.shared.own(edited, session: session, client: "RoundUndoCheck")
    defer {
        AIProjectSessions.shared.release(edited)
        close(edited)
    }
    func callEdited(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(edited.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundUndoCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    _ = await callEdited(.setText, ["text": "AI edit", "start": 1, "duration": 1])
    let editedRound = AISession.shared.round(for: edited)
    editedRound.finishRound()
    // A hand edit (no AI context; the step only closes its undo group, as a run loop pass would after a real event).
    AIUndoGrouping.step(edited.effectiveUndoManager) { edited.perform { $0.textOverlays[0].text = "Changed by hand" } }
    let byHand = edited.state
    let refused = await callEdited(.undo, ["round": true])
    checks.require(failed(refused) && refused.encodedString().contains("changed_during_round") && edited.state == byHand,
                   "a hand edit after the round: undo round=true is refused and the hand edit stays (\(refused.encodedString().prefix(160)))")
    checks.require(!refused.encodedString().contains("undo steps"),
                   "and it never advises undo steps, which would pop the person's own edit first")
    checks.require(!editedRound.undoRound(project: edited) && edited.state == byHand
                   && editedRound.undoRefusal(edited, byAI: false) == .othersChanged,
                   "the banner's Undo This Round refuses too (B139): it would take the person's hand edit back")
    // The person takes their own edit back with ⌘Z: the round is the AI's alone again, and both undos take it back.
    edited.effectiveUndoManager?.undo()
    checks.require(editedRound.undoRefusal(edited, byAI: false) == .othersChanged,
                   "a hand edit undone by the person still counts: the round saw it (the person can redo it)")
    editedRound.finishRound()
    _ = await callEdited(.setText, ["text": "A new round", "start": 2, "duration": 1])
    checks.require(editedRound.undoRefusal(edited, byAI: true) == nil && editedRound.undoRound(project: edited),
                   "a new round without others' changes: the banner's Undo This Round takes it back")
    editedRound.finishRound()
    _ = AIUndoGrouping.step(edited.effectiveUndoManager) { edited.restoreTimeline(start) }   // back to the start for what follows

    // The AI's own job landing after the round ended (generated subtitles, a translation): a task the call started commits
    // later, in that call's context (the router binds the round it ran in). It is the round's own change: undo round=true is
    // not refused and takes it back too.
    _ = await callEdited(.setText, ["text": "Job's round", "start": 1, "duration": 1])
    editedRound.finishRound()
    let context = AICallContext(session: session, client: "RoundUndoCheck", project: edited.shortID).within(editedRound)
    let landing = AICallContext.$current.withValue(context) {
        Task { @MainActor in edited.perform { $0.textOverlays.append(TextOverlay(text: "Landed later", timelineStart: 3, duration: 1, row: 0)) } }
    }
    _ = await landing.value
    let afterLanding = await callEdited(.undo, ["round": true])
    checks.require(!failed(afterLanding) && edited.state == start,
                   "a job of the round landing later is the round's: undo round=true takes the round back (\(afterLanding.encodedString().prefix(160)))")

    // Stop: right after it, the AI's undo round=true is refused by the Stop gate and changes nothing.
    _ = await callEdited(.setText, ["text": "Before Stop", "start": 2, "duration": 1])
    editedRound.stop()
    let stopped = edited.state
    let afterStop = await callEdited(.undo, ["round": true])
    checks.require(failed(afterStop) && afterStop.encodedString().contains("pressed Stop") && edited.state == stopped,
                   "after Stop, undo round=true is refused and nothing changes (\(afterStop.encodedString().prefix(160)))")
}

// What counts as the round's own (Codex CXRCPT3 A): a person's draft settled by the AI's save (or by the autosave its edit
// scheduled, which inherits the call's context) is the person's, and a job of an earlier round landing in a newer round is not
// the newer round's. Either way undo round=true is refused and nothing is taken back.
@MainActor
func runRoundOwnershipChecks(_ checks: Checks, media: Media) async throws {
    var start = media.startingState()
    let marker = ClipMarker(sourceTime: 0.1)
    start.textOverlays[0].markers = [marker]
    let project = try makeProject("RoundOwnership.skycut", in: media.work.appendingPathComponent("round-ownership"), state: start)
    let session = "round-ownership-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "RoundUndoCheck")
    defer {
        AIProjectSessions.shared.release(project)
        close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundUndoCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    func failed(_ result: JSONValue) -> Bool { result["isError"]?.boolValue == true }
    let round = AISession.shared.round(for: project)

    // The round is over; the person types a marker note; the AI saves the project, which settles the draft first.
    _ = await call(.setText, ["text": "AI edit", "start": 1, "duration": 1])
    round.finishRound()
    let ref = MarkerRef(owner: .text(start.textOverlays[0].id), markerID: marker.id)
    project.updateMarkerDraft(ref, text: "Typed by hand")
    let saved = await call(.saveProject, [:])
    checks.require(!failed(saved) && project.state.marker(ref)?.text == "Typed by hand",
                   "save_project settles the person's marker note (\(saved.encodedString().prefix(160)))")
    let draftUndo = await call(.undo, ["round": true])
    checks.require(failed(draftUndo) && draftUndo.encodedString().contains("changed_during_round")
                   && project.state.marker(ref)?.text == "Typed by hand",
                   "a draft settled by the AI's save is the person's: undo round=true is refused and the note stays "
                   + "(\(draftUndo.encodedString().prefix(160)))")

    // A job started in one round lands after the next round began: it is not the newer round's own.
    _ = await call(.setText, ["text": "Round two", "start": 2, "duration": 1])
    let roundTwo = round.id
    let job = AICallContext(session: session, client: "RoundUndoCheck", project: project.shortID).within(round)
    round.finishRound()
    _ = await call(.setText, ["text": "Round three", "start": 3, "duration": 1])
    checks.require(round.id != roundTwo && round.phase == .working, "a new round began")
    let landing = AICallContext.$current.withValue(job) {
        Task { @MainActor in
            project.perform { $0.textOverlays.append(TextOverlay(text: "Round two's job", timelineStart: 4, duration: 1, row: 0)) }
        }
    }
    _ = await landing.value
    let landed = project.state
    let lateUndo = await call(.undo, ["round": true])
    checks.require(failed(lateUndo) && project.state == landed,
                   "an earlier round's job landing in a newer round is not its own: undo round=true is refused and keeps it "
                   + "(\(lateUndo.encodedString().prefix(160)))")
}

// The person's typing is never the AI's (Codex CXRCPT5 finding 5). A field that commits as it resigns (the inspector's numbers),
// resigned by the AI's save, is the person's: undo round=true then refuses. A subtitle draft on a cue the AI changed, still
// open when a round undo arrives, is settled as the person's first: undo round=true and the banner's Undo This Round both
// refuse (B139) and the draft is kept, never cleared; going back to a version keeps it in the version saved before.
@MainActor
func runTypingChecks(_ checks: Checks, media: Media) async throws {
    var start = media.startingState()
    let cue = SubtitleCue(start: 0.5, end: 1.5, text: "Before the round")
    start.subtitle = SubtitleDocumentModel(cues: [cue])
    let project = try makeProject("Typing.skycut", in: media.work.appendingPathComponent("typing"), state: start)
    let session = "typing-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "RoundUndoCheck")
    let resign = VideoEditProject.resignFields
    defer {
        VideoEditProject.resignFields = resign
        AIProjectSessions.shared.release(project)
        close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "RoundUndoCheck", session: session)
        return await router.routeValidated(request, tool: tool, begin: { true }).result
    }
    func refused(_ result: JSONValue) -> Bool {
        result["isError"]?.boolValue == true && result.encodedString().contains("changed_during_round")
    }
    let round = AISession.shared.round(for: project)

    // A position typed in a field that commits synchronously as it resigns, resigned by the AI's save_project.
    let title = start.textOverlays[0].id
    func position() -> Double? { project.state.textOverlays.first { $0.id == title }?.timelineStart }
    var typed: Double? = 3.5
    VideoEditProject.resignFields = { project in
        guard let start = typed else { return }
        typed = nil
        _ = AIUndoGrouping.step(project.effectiveUndoManager) {
            project.perform { state in
                if let index = state.textOverlays.firstIndex(where: { $0.id == title }) { state.textOverlays[index].timelineStart = start }
            }
        }
    }
    _ = await call(.setText, ["text": "AI edit", "start": 1, "duration": 1])
    let saved = await call(.saveProject, [:])
    let undone = await call(.undo, ["round": true])
    checks.require(saved["isError"]?.boolValue != true && refused(undone) && position() == 3.5,
                   "a field resigned by the AI's save is the person's: undo round=true refuses and keeps it (\(undone.encodedString().prefix(160)))")

    // A subtitle draft on a cue the AI changed, open when undo round=true arrives.
    func draft(_ text: String) {
        project.beginSubtitleDraft(cueID: cue.id)
        project.updateSubtitleDraft(cueID: cue.id, text: text)
    }
    round.finishRound()
    _ = aiEdit(project) { $0.subtitle?.cues[0].text = "Changed by the AI" }
    draft("Typed by hand")
    let draftUndo = await call(.undo, ["round": true])
    checks.require(refused(draftUndo) && project.subtitleDraft == nil && project.state.subtitleCue(cue.id)?.text == "Typed by hand",
                   "a draft open at undo round=true is the person's: refused, the draft committed, not cleared "
                   + "(\(project.state.subtitleCue(cue.id)?.text ?? "nil"), \(draftUndo.encodedString().prefix(120)))")

    // The banner's Undo This Round, the same; the draft is settled as an undo step of its own, no group left open after it
    // (Codex CXRCPT6 finding 4, swept: an open group takes in whatever registers next, the AI's next edit included).
    round.finishRound()
    _ = aiEdit(project) { $0.subtitle?.cues[0].text = "Changed by the AI again" }
    draft("Typed again")
    let manager = project.effectiveUndoManager
    checks.require(!round.undoRound(project: project) && round.undoRefusal(project, byAI: false) == .othersChanged
                   && project.subtitleDraft == nil && project.state.subtitleCue(cue.id)?.text == "Typed again"
                   && manager?.groupingLevel == 0,
                   "a draft open at the banner's Undo This Round is the person's: refused, the draft committed as its own step "
                   + "(undo groups left open: \(manager?.groupingLevel ?? -1))")

    // Going back to a version (undo version=): the draft is kept in the version saved before going back, as an undo step of
    // its own: ⌘Z after going back returns the typed text, a second ⌘Z the text before it (Codex CXRCPT6 finding 4).
    let version = round.beforeVersion ?? ""
    draft("Typed before going back")
    let back = try await AIProjectTools.undo(AIToolArguments(["version": .string(version)]), project)
    let before = back.payload["saved_before_going_back"]?.stringValue
    let kept = versionFiles(project).first { $0.id == before }.flatMap { try? VideoEditProjectIO.load(from: $0.url) }
    checks.require(project.subtitleDraft == nil && kept?.timeline.subtitleCue(cue.id)?.text == "Typed before going back",
                   "going back keeps the draft in the version saved before (\(before ?? "nil"), \(version))")
    let wentBackTo = project.state.subtitleCue(cue.id)?.text
    manager?.undo()
    let firstUndo = project.state.subtitleCue(cue.id)?.text
    manager?.undo()
    let secondUndo = project.state.subtitleCue(cue.id)?.text
    checks.require(wentBackTo != "Typed before going back" && firstUndo == "Typed before going back" && secondUndo == "Typed again",
                   "⌘Z after going back returns the typed text, a second ⌘Z the text before it "
                   + "(\(wentBackTo ?? "nil") → \(firstUndo ?? "nil") → \(secondUndo ?? "nil"))")

    // Nothing typed: going back is one undo step, with no empty one before it (a ⌘Z that would do nothing).
    round.finishRound()
    let beforeEdit = project.state
    _ = aiEdit(project) { $0.subtitle?.cues[0].text = "Changed by the AI once more" }
    let edited = project.state
    _ = try await AIProjectTools.undo(AIToolArguments(["version": .string(round.beforeVersion ?? "")]), project)
    manager?.undo()
    let returned = project.state
    manager?.undo()
    checks.require(returned == edited && project.state == beforeEdit,
                   "with nothing typed, ⌘Z after going back returns what it left and a second ⌘Z the edit before it")
    try await runTypingOverAChangeChecks(checks, project: project, cue: cue.id, call: call)
}

// A draft begun before the AI changed its cue or marker note, still open (Codex CXRCPT6 finding 3): settling it would drop it
// (its baseline no longer matches). Where the round's starting point or the version puts back the text it began on, undo
// round=true, the banner's Undo This Round and going back go ahead and leave the draft pending, so it commits afterwards (the
// fresh review of round 2a: refusing only left it to the next autosave, which drops it); where they don't (the AI changed the
// cue before the draft began too), all three refuse, saying the person is typing, and keep the draft as it is. The fields
// resign as the cell being typed in does: committing its draft as it loses focus (so a kept draft's field must not resign).
@MainActor
private func runTypingOverAChangeChecks(_ checks: Checks, project: VideoEditProject, cue: UUID,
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
    /// Gone back to `began` with the draft still pending, and the draft then commits.
    func landed(_ typed: String, on began: String?) -> Bool {
        let pending = text() == began && project.subtitleDraft?.text == typed
        project.commitSubtitleDraft()
        return pending && text() == typed
    }

    let began = typeOver("Typed over a change", then: "Changed by the AI meanwhile")
    let undone = await call(.undo, ["round": true])
    checks.require(undone["isError"]?.boolValue != true && landed("Typed over a change", on: began),
                   "a draft begun before the AI changed its cue: undo round=true puts the cue back and the draft commits "
                   + "(\(text() ?? "nil"), \(undone.encodedString().prefix(120)))")
    let beganAgain = typeOver("Typed over another change", then: "Changed by the AI again meanwhile")
    checks.require(round.undoRound(project: project) && landed("Typed over another change", on: beganAgain),
                   "the banner's Undo This Round the same (\(text() ?? "nil"))")
    let beganBefore = typeOver("Typed before going back over a change", then: "Changed before going back")
    let back = await goingBack(to: round.beforeVersion)
    checks.require(back == "went back" && landed("Typed before going back over a change", on: beganBefore),
                   "going back to the version from before the change the same: \(back)")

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

    // A marker note begun before the AI changed it: undo round=true puts the note back and the draft commits.
    let marker = ClipMarker(sourceTime: 0.1, text: "Note before the round")
    let title = project.state.textOverlays[0].id
    _ = aiEdit(project) { $0.textOverlays[0].markers = [marker] }
    round.finishRound()
    let ref = MarkerRef(owner: .text(title), markerID: marker.id)
    project.updateMarkerDraft(ref, text: "Note typed over a change")
    _ = aiEdit(project) { $0.textOverlays[0].markers[0].text = "Note changed by the AI" }
    let markerUndone = await call(.undo, ["round": true])
    let notePending = project.state.marker(ref)?.text == "Note before the round" && project.markerDraft?.text == "Note typed over a change"
    project.commitMarkerDraft()
    checks.require(markerUndone["isError"]?.boolValue != true && notePending && project.state.marker(ref)?.text == "Note typed over a change",
                   "a marker note begun before the AI changed it: undo round=true puts it back and the note commits "
                   + "(\(project.state.marker(ref)?.text ?? "nil"), \(markerUndone.encodedString().prefix(120)))")
}
