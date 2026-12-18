import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// SkyCut's own time per round (edit receipt plan section 10; AIRoundTime), on real App objects through the real router:
// two calls at once count once, a call's wait for its turn is kept apart, a job of the round landing later adds its time, the
// idle tail, calls after the round and their jobs add nothing, a new round starts at zero (a read that got its turn before it
// adds nothing), and get_status shows the latest round, kept when the open project is opened again, none after a fresh open;
// another file opened into the window mid-round inherits none of the round (its first edit begins one).
// The calls held open are changes reads held in their transcription by a stand-in recognizer (no speech model is asked).
// They need macOS 26 (the receipt transcribes only there; CI's runners have it): elsewhere they fail.

@MainActor
func runRoundTimeChecks(_ checks: Checks, media: Media) async throws {
    guard #available(macOS 26.0, *) else {
        checks.require(false, "the round's time checks need macOS 26")
        return
    }
    let folder = try media.seededFolder("round-time")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    start.audioTracks = [EditLane(clips: [EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 6, timelineStart: 0)])]
    let project = try makeProject("RoundTime.skycut", in: folder, state: start)
    let session = "edit-receipt-round-time-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    let available = TranscriptionTask.speechIsAvailable, recognize = EditReceiptTranscription.recognize
    let recognizer = HeldRecognizer()
    TranscriptionTask.speechIsAvailable = { true }
    EditReceiptTranscription.recognize = { _, _ in try await recognizer.run() }
    setenv("SRTFLOW_RECEIPT_TRANSCRIBE", "1", 1)
    defer {
        setenv("SRTFLOW_RECEIPT_TRANSCRIBE", "0", 1)
        TranscriptionTask.speechIsAvailable = available
        EditReceiptTranscription.recognize = recognize
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = named["project"] ?? .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: tool, begin: { true }).result
        return (try? JSONValue.decode(Data((result["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").utf8))) ?? result
    }

    // The round's first edit (the music's head trimmed: no words in the index, so each changes read transcribes it).
    let music = String(project.state.audioTracks[0].clips[0].id.uuidString.prefix(8))
    _ = await call(.editClip, ["clip_id": .string(music), "source_in": 1])
    let round = AISession.shared.round(for: project)
    checks.require(round.phase == .working && round.time.seconds > 0 && round.time.queued < 0.05,
                   "the round's first edit counts its own time (\(round.time.seconds) s, \(round.time.queued) s queued)")

    // Two reads at once, each held 0.6 s in its transcription: their overlap counts once.
    let beforeOverlap = round.time.seconds, overlapStarted = Date()
    recognizer.holds = true
    let first = Task { await call(.getTimeline, ["changes": true]) }
    let second = Task { await call(.getTimeline, ["changes": true]) }
    await until { recognizer.started >= 2 }
    try? await Task.sleep(nanoseconds: 600_000_000)
    recognizer.holds = false
    _ = await first.value
    _ = await second.value
    let overlap = round.time.seconds - beforeOverlap, span = Date().timeIntervalSince(overlapStarted)
    checks.require(recognizer.started == 2 && overlap > 0.55 && overlap <= span + 0.01,
                   "two calls at once count once (\(overlap) s added in \(span) s)")

    // A call waiting 0.6 s for its turn behind the person's work on the project's line: the wait is kept apart.
    let (worked, queued) = (round.time.seconds, round.time.queued)
    let gate = Gate()
    let holder = Task { await router.onProjectLine(project, tool: "hold") { await gate.wait() } }
    try? await Task.sleep(nanoseconds: 50_000_000)
    let waiting = Task { await call(.setText, ["text": "Waited", "start": 1, "duration": 1]) }
    try? await Task.sleep(nanoseconds: 600_000_000)
    gate.open()
    await holder.value
    _ = await waiting.value
    checks.require(round.time.queued - queued > 0.45 && round.time.seconds - worked < 0.3,
                   "a call's wait for its turn is kept apart (\(round.time.queued - queued) s queued, \(round.time.seconds - worked) s worked)")

    // A job the round started, landing later: its time is added.
    let context = AICallContext(session: session, client: "EditReceiptCheck", project: project.shortID, stopsWith: project.shortID)
    let beforeJob = round.time.seconds, jobStarted = Date()
    let job = AICallContext.$current.withValue(context.within(round)) { AIJobs.shared.start(.subtitles, progress: { nil }, cancel: {}) }
    try? await Task.sleep(nanoseconds: 400_000_000)
    AIJobs.shared.finish(job, .done)
    let landed = round.time.seconds - beforeJob, ran = Date().timeIntervalSince(jobStarted)
    checks.require(landed > 0.35 && landed <= ran + 0.01, "a job of the round landing later adds its time (\(landed) s of \(ran) s)")

    // A download tried again (Download again: AIJobs.reopen) counts its attempts, 0.3 s and 0.2 s, never the 0.8 s between them
    // (Codex CXRCPT7 finding 3).
    let beforeRetry = round.time.seconds
    let retried = AICallContext.$current.withValue(context.within(round)) { AIJobs.shared.start(.upscale, progress: { nil }, cancel: {}) }
    try? await Task.sleep(nanoseconds: 300_000_000)
    AIJobs.shared.finish(retried, .failed)
    try? await Task.sleep(nanoseconds: 800_000_000)
    AIJobs.shared.reopen(retried)
    try? await Task.sleep(nanoseconds: 200_000_000)
    AIJobs.shared.finish(retried, .done)
    let attempts = round.time.seconds - beforeRetry
    checks.require(attempts > 0.45 && attempts < 1, "a download tried again counts its attempts only (\(attempts) s, 1.3 s since it began)")

    // The idle tail ends the round and adds nothing, nor does a call after it, nor a job such a call starts (Codex CXRCPT7
    // finding 2: listen mix=true measures in a job, as export_video renders in one); get_status shows the round, kept.
    let ended = round.time
    try? await Task.sleep(nanoseconds: 200_000_000)
    round.finishRound()
    _ = await call(.getTimeline, [:])
    let measured = await call(.listen, ["mix": true, "to": 1])
    checks.require(round.phase == .finished && round.time == ended && measured["mix"] != nil,
                   "the idle tail and a call after the round add nothing, nor its job (\(round.time.seconds - ended.seconds) s added)")
    let shown = (await call(.getStatus, [:]))["project"]?["round"]
    checks.require(shown?["phase"] == "finished" && shown?["edits"]?.doubleValue == Double(round.changeCount)
                   && shown?["fixes"]?.doubleValue == 0 && shown?["skycut_seconds"]?.doubleValue == (ended.seconds * 10).rounded() / 10
                   && shown?["queued_seconds"]?.doubleValue == (ended.queued * 10).rounded() / 10,
                   "get_status shows the latest round (\(shown?.encodedString() ?? "none"))")

    try await checkOpenAgain(checks, project: project, round: round, session: session, folder: folder, call: call)

    // The next round starts at zero, even beside a read that got its turn before it began and ends inside it (Codex CXRCPT7
    // finding 2): a since read of the last round transcribes the trimmed music and holds while the AI's next edit begins it.
    let reads = recognizer.started
    recognizer.holds = true
    let early = Task { await call(.getTimeline, ["changes": true, "since": .string(round.beforeVersion ?? "")]) }
    await until { recognizer.started > reads }
    try? await Task.sleep(nanoseconds: 300_000_000)
    let next = Date()
    _ = await call(.setText, ["text": "Next round", "start": 2, "duration": 1])
    let took = Date().timeIntervalSince(next)
    try? await Task.sleep(nanoseconds: 300_000_000)
    recognizer.holds = false
    _ = await early.value
    checks.require(recognizer.started > reads && round.phase == .working && round.time.seconds <= took + 0.01
                   && round.time.queued < 0.05,
                   "a new round starts at zero, a read that began before it adds nothing (\(round.time.seconds) s of a \(took) s call)")

    // Opened again while it works, the round goes on as it was: the same round, its edits and time (the fresh review of round 2b).
    let views = AISession.shared.defaultViewMode(session: session)
    AISession.shared.setDefaultViewMode(.background, session: session)   // opened in the background: no window comes forward
    let working = (id: round.id, edits: round.changeCount, time: round.time)
    let reopened = await call(.openProject, ["path": .string(project.documentURL?.path ?? "")])
    AISession.shared.setDefaultViewMode(views, session: session)
    checks.require(reopened["already_open"] == true && round.phase == .working && round.id == working.id
                   && round.changeCount == working.edits && round.time == working.time,
                   "opening the open project again while its round works keeps that round (\(round.changeCount) edits)")
    try await checkAnotherDocument(checks, project: project, round: round, session: session, folder: folder, call: call)
}

/// Another file opened into the window while a round works inherits none of it (Codex CXRCPT9 finding 1): open_project after
/// close_project in the main window within the idle period (AIProjectOpenTools.landed rebases the round), or the person's own
/// open (nothing rebases it). An export started before the new document's first edit counts for no round, and that edit begins
/// the round with the snapshot of then: a change the person made before it is the start the receipt compares with.
@MainActor
private func checkAnotherDocument(_ checks: Checks, project: VideoEditProject, round: AIRound, session: String, folder: URL,
                                  call: (MCPToolName, [String: JSONValue]) async -> JSONValue) async throws {
    var start = TimelineState()
    start.mainClips = [project.state.mainClips[0]]
    var files: [URL] = []
    for name in ["RoundTime B.skycut", "RoundTime C.skycut"] {
        let made = try makeProject(name, in: folder, state: start)
        if let url = made.documentURL { files.append(url) }
        _ = OpenProjects.shared.close(made)
    }
    guard files.count == 2, round.phase == .working else { return checks.require(false, "a working round and two other project files") }
    func holdsStart(_ state: TimelineState) -> Bool {
        let store = ProjectVersionStore.for(project)
        store.refresh()
        let saved = store.versions.first { $0.id == round.beforeVersion }
        return saved.map { ProjectVersionFiles.canonicalTimeline(ofFile: $0.url) == ProjectVersionFiles.canonical(state) } == true
    }
    await project.openProject(at: files[0])
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")   // open_project's landing in the window
    round.rebase(project: project)                                                         // (AIProjectOpenTools.landed)
    let context = AICallContext(session: session, client: "EditReceiptCheck", project: project.shortID, stopsWith: project.shortID)
    let export = AICallContext.$current.withValue(context.within(round)) { AIJobs.shared.start(.export, progress: { nil }, cancel: {}) }
    try? await Task.sleep(nanoseconds: 400_000_000)
    title(project, "The person's")   // B changed by hand before the AI's first edit, which takes that title out again
    let personal = project.state, began = Date()
    _ = await call(.deleteItems, ["ids": .array([.string(String(project.state.textOverlays[0].id.uuidString.prefix(8)))])])
    let took = Date().timeIntervalSince(began)
    AIJobs.shared.finish(export, .done)
    round.finishRound()
    let receipt = try? await EditReceiptTool.read(project, since: round.beforeVersion ?? "", reader: .popover)?.outcome.receipt
    checks.require(round.changeCount == 1 && round.time.seconds <= took + 0.01,
                   "an export before the new document's first edit counts for no round (\(round.time.seconds) s, a \(took) s edit)")
    checks.require(holdsStart(personal) && (receipt?.counts.changed ?? 0) > 0,
                   "the round starts at the AI's first edit: the receipt lists its change (\(receipt?.summary ?? "no receipt"))")

    // The person opens C into the window while a round works on B (nothing rebases it; this session's calls are refused as
    // "replaced" until it opens C, another session may take the main window's project over): the next change begins C's round.
    _ = await call(.setText, ["text": "On B", "start": 1, "duration": 1])
    await project.openProject(at: files[1])
    let working = round.phase == .working && !round.belongs(to: project)
    round.beginIfNeeded(project: project)
    checks.require(working && round.belongs(to: project) && round.phase == .working && round.changeCount == 0,
                   "a file the person opened mid-round begins its own round at the next change (\(round.changeCount) edits)")
}

/// open_project on the file already open keeps its finished round as it was: its numbers, a fix it counted, its receipt and
/// Undo This Round (they went to zero with the phase kept: Codex CXRCPT7 finding 4); a fresh open has no round before one begins.
@MainActor
private func checkOpenAgain(_ checks: Checks, project: VideoEditProject, round: AIRound, session: String, folder: URL,
                            call: (MCPToolName, [String: JSONValue]) async -> JSONValue) async throws {
    let views = AISession.shared.defaultViewMode(session: session)
    AISession.shared.setDefaultViewMode(.background, session: session)   // opened in the background: no window comes forward
    defer { AISession.shared.setDefaultViewMode(views, session: session) }
    round.noteFixed(1)
    let kept = (await call(.getStatus, [:]))["project"]?["round"]
    let shows = (RoundReceiptStore.showsReceipt(round, in: project), round.canUndoRound(project))
    let again = await call(.openProject, ["path": .string(project.documentURL?.path ?? "")])
    let reopened = (await call(.getStatus, [:]))["project"]?["round"]
    checks.require(again["already_open"] == true && kept?["phase"] == "finished" && kept?["fixes"]?.doubleValue == 1
                   && reopened == kept && shows == (true, true)
                   && (RoundReceiptStore.showsReceipt(round, in: project), round.canUndoRound(project)) == (true, true),
                   "opening the open project again keeps its finished round (\(reopened?.encodedString() ?? "none"))")

    var start = TimelineState()
    start.mainClips = [project.state.mainClips[0]]
    let closed = try makeProject("RoundTime fresh.skycut", in: folder, state: start)
    let url = closed.documentURL
    _ = OpenProjects.shared.close(closed)
    let opened = await call(.openProject, ["path": .string(url?.path ?? "")])
    let id = opened["project"]?.stringValue ?? ""
    let fresh = (await call(.getStatus, ["project": .string(id)]))["project"]
    checks.require(!id.isEmpty && fresh?["id"]?.stringValue == id && fresh?["round"] == nil,
                   "a fresh open has no round before one begins (\(fresh?["round"]?.encodedString() ?? "none"))")
    if let freshProject = OpenProjects.shared.project(shortID: id) {
        AIProjectSessions.shared.release(freshProject)
        _ = OpenProjects.shared.close(freshProject)
    }
}
