import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// A read that can be retried keeps its baseline, and a comparison writes nothing (Codex CXRCPT1 S6, S7):
// - the transcription slot busy (another job transcribing): the receipt says to read again, and the rolling baseline stays,
//   so the next read compares the same change; once words are not to be had for that reason it moves on; a recognizer that
//   failed fails the same way next time: the baseline moves on at once (CXRCPT2 H);
// - a stretch whose language couldn't be told is not asked again (acceptance 13.5 item 2);
// - since=<version> reads the version without writing the motion marks an opened project writes;
// - cancelling the receipt's transcription cancels only what its run owns, never a translation beside it (CXRCPT2 K).
// They are deterministic and run on every runner (Codex CXRCPT3 CI): a recognizer is stood in as available
// (`TranscriptionTask.speechIsAvailable`) and is never asked anything (the slot is stood in busy, the recognition stood in
// failing, the cancel stops the run before the recognizer). They need macOS 26 (CI's runners have it): elsewhere they fail.

@MainActor
func runRetryChecks(_ checks: Checks, media: Media) async throws {
    try checkComparisonWritesNothing(checks, media: media)
    guard #available(macOS 26.0, *) else {
        checks.require(false, "the busy-slot retry, the failed recognizer and the owned cancel need macOS 26")
        return
    }
    let available = TranscriptionTask.speechIsAvailable
    TranscriptionTask.speechIsAvailable = { true }
    defer { TranscriptionTask.speechIsAvailable = available }
    await checkCancelLeavesTranslation(checks)
    let folder = try media.seededFolder("retry")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    start.audioTracks = [EditLane(clips: [EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 6, timelineStart: 0)])]
    let project = try makeProject("Retry.skycut", in: folder, state: start)
    project.invalidateDocumentGeneration()   // a fresh document: its baseline is taken at the change below
    let session = "edit-receipt-retry-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    let busy = EditReceiptTranscription.slotIsBusy
    defer {
        EditReceiptTranscription.slotIsBusy = busy
        setenv("SRTFLOW_RECEIPT_TRANSCRIBE", "0", 1)
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func read() async -> JSONValue {
        let request = MCPBridge.Request(tool: MCPToolName.getTimeline.rawValue, arguments: ["project": .string(project.shortID), "changes": true],
                                        client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: .getTimeline, begin: { true }).result
        let text = result["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
        return (try? JSONValue.decode(Data(text.utf8))) ?? result
    }
    // The audio file's head trimmed (no role: it may carry words): its heard source changed, and it has no words in the
    // index (missing words).
    project.perform { $0.audioTracks[0].clips[0].sourceStart = 1; $0.audioTracks[0].clips[0].sourceDuration = 5 }
    setenv("SRTFLOW_RECEIPT_TRANSCRIBE", "1", 1)
    EditReceiptTranscription.slotIsBusy = { true }
    let first = await read()
    checks.require(first["notes"]?.arrayValue?.contains { $0.stringValue?.contains("read the changes again later") == true } == true,
                   "a busy transcription slot: the read says to read again (\(first.encodedString().prefix(240)))")
    let second = await read()
    checks.require(second["changes"]?["changes"]?.arrayValue?.isEmpty == false,
                   "and the next read compares the same change again: the baseline stayed (\(second.encodedString().prefix(240)))")
    setenv("SRTFLOW_RECEIPT_TRANSCRIBE", "0", 1)
    EditReceiptTranscription.slotIsBusy = busy
    _ = await read()
    let settled = await read()
    checks.require(settled["changes"]?["summary"]?.stringValue?.hasPrefix("No changes") == true,
                   "once no read could do better, the baseline moves on (\(settled.encodedString().prefix(200)))")

    // Codex CXRCPT2 H: a recognizer that fails (no language detected in it) fails the same way next time: the read says so
    // and the baseline moves on at once.
    let recognize = EditReceiptTranscription.recognize
    defer { EditReceiptTranscription.recognize = recognize }
    EditReceiptTranscription.recognize = { _, _ in throw AIToolError("no language was detected") }
    setenv("SRTFLOW_RECEIPT_TRANSCRIBE", "1", 1)
    project.perform { $0.audioTracks[0].clips[0].sourceStart = 2; $0.audioTracks[0].clips[0].sourceDuration = 4 }
    let failed = await read()
    checks.require(failed["notes"]?.arrayValue?.contains { $0.stringValue?.contains("missing words failed") == true } == true,
                   "a recognizer that failed: the read says so (\(failed["notes"]?.encodedString() ?? "no notes"))")
    let after = await read()
    checks.require(after["changes"]?["summary"]?.stringValue?.hasPrefix("No changes") == true,
                   "and the baseline moved on: the next read has nothing new (\(after.encodedString().prefix(200)))")

    // Acceptance 13.5 item 2: a stretch whose language couldn't be told (so little speech) fails the same way every time, so a
    // read missing it again doesn't ask again: change, read, undo, read, then the same again asks the recognizer nothing more
    // (an undo bringing a clip back paid 4 s on every read).
    var asked = 0
    EditReceiptTranscription.recognize = { _, _ in
        asked += 1
        throw LanguageUndetectedError()
    }
    var notes: [String] = [], firstCycle = 0
    for (cycle, start) in [3.0, 2, 3, 2].enumerated() {
        if cycle == 2 { (firstCycle, notes) = (asked, []) }
        project.perform { $0.audioTracks[0].clips[0].sourceStart = start; $0.audioTracks[0].clips[0].sourceDuration = 6 - start }
        notes += (await read())["notes"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }
    checks.require(firstCycle >= 1 && asked == firstCycle && notes.filter { $0.contains("failed before") }.count == 2,
                   "the same change and undo again ask nothing more: unverified at once (asked \(firstCycle), then \(asked): \(notes))")
    // The fresh review of round 2d: detection listens to the whole batch, so a stretch that failed before goes again beside one
    // that hasn't (another file's): the recognizer is asked once more, about both.
    var sent = 0
    EditReceiptTranscription.recognize = { clips, _ in
        (asked, sent) = (asked + 1, clips.count)
        throw LanguageUndetectedError()
    }
    project.perform {
        $0.audioTracks[0].clips[0].sourceStart = 3
        $0.audioTracks[0].clips[0].sourceDuration = 3
        $0.audioTracks.append(EditLane(clips: [EditClip(sourceURL: media.work.appendingPathComponent("edge.wav"), isAudioOnly: true,
                                                        sourceDuration: 2.5, timelineStart: 0)]))
    }
    _ = await read()
    checks.require(asked == firstCycle + 1 && sent >= 2, "a batch with a new stretch is sent whole (asked \(asked - firstCycle) more, \(sent) stretches)")
    // Codex CXRCPT10 finding 4: detection listened to one probe of a request (a silent intro, say), so another request whose
    // stretches all lie inside ones that failed (here 3-6 s of the music twice, inside 1-6 s and 3-6 s) is asked again: it may
    // hold the speech the probe missed.
    let before = asked
    project.perform { $0.audioTracks[0].clips[0].sourceStart = 4; $0.audioTracks[0].clips[0].sourceDuration = 2 }
    _ = await read()
    checks.require(asked == before + 1, "another request inside stretches that failed is asked again (asked \(asked - before) more)")
}

/// Codex CXRCPT2 K: the receipt cancelling its transcription (`cancel(owning:)`) leaves a translation job beside it alone.
@available(macOS 26.0, *)
@MainActor
private func checkCancelLeavesTranslation(_ checks: Checks) async {
    let coordinator = TranslationJobCoordinator.shared
    let translation = Task { @MainActor in
        try await coordinator.translate([.init(cueID: UUID(), text: "hello")], source: nil, target: Locale.Language(identifier: "de"))
    }
    for _ in 0..<50 where !coordinator.isBusy { try? await Task.sleep(nanoseconds: 20_000_000) }
    let waiting = coordinator.isBusy
    var taken: ExportCancellationToken?
    var ended: Error?
    do {
        _ = try await TranscriptionTask.shared.transcribeOnly(clips: [], sourceLocaleID: "en-US") { token in
            taken = token
            TranscriptionTask.shared.cancel(owning: token)
        }
    } catch {
        ended = error
    }
    checks.require(taken?.isCancelled == true && ended is CancellationError,
                   "the receipt's cancel took its run's token and cancelled it: the run stopped (\(String(describing: ended)))")
    checks.require(waiting && coordinator.isBusy, "cancelling the receipt's transcription leaves a translation beside it running")
    coordinator.cancel()
    _ = try? await translation.value
}

/// A saved version read for since=… writes no motion mark beside a motion movie it plays (opening the project would).
@MainActor
private func checkComparisonWritesNothing(_ checks: Checks, media: Media) throws {
    let folder = media.work.appendingPathComponent("since-read", isDirectory: true)
    let motion = folder.appendingPathComponent("SkyCut/Motion", isDirectory: true)
    try FileManager.default.createDirectory(at: motion, withIntermediateDirectories: true)
    let movie = motion.appendingPathComponent("motion-" + String(repeating: "ab", count: 32) + ".mov")
    try FileManager.default.copyItem(at: media.talk, to: movie)
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: movie, sourceDuration: 9, timelineStart: 0, info: media.talkInfo)]
    let file = folder.appendingPathComponent("Version.skycut")
    _ = try VideoEditProjectIO.save(state, to: file, motionCaches: .reference)
    let mark = WebMotionProjectFiles.plainMark(beside: movie)
    try? FileManager.default.removeItem(at: mark)
    _ = try VideoEditProjectIO.load(from: file, markingPlainUses: false)
    checks.require(!FileManager.default.fileExists(atPath: mark.path), "reading a version to compare writes no motion mark")
    _ = try VideoEditProjectIO.load(from: file)
    checks.require(FileManager.default.fileExists(atPath: mark.path), "(opening it does: the mark is the loader's own)")
}
