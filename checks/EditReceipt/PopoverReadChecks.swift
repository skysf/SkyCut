import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// The AI banner popover's read while it transcribes (Codex CXRCPT5 finding 6), on real App objects through the real router.
// The round trims a sound with no words in the index, so every read of the round transcribes its missing words; a stand-in
// recognizer the check holds open stands in for the speech model (none is asked or downloaded):
// - the timeline changed while an open popover's read transcribed: that read is dropped, never shown as current, and the
//   popover reads again, so what it shows is the timeline as it is now;
// - the popover closed while its read transcribed: the read and its transcription stop (the slot is free for the person's
//   Generate and the AI), and the next open reads again (Codex CXRCPT5, long untranscribed projects).
// They need macOS 26 (the receipt transcribes only there; CI's runners have it): elsewhere they fail.

@MainActor
func runPopoverReadChecks(_ checks: Checks, media: Media) async throws {
    guard #available(macOS 26.0, *) else {
        checks.require(false, "the popover's transcribing reads need macOS 26")
        return
    }
    let folder = try media.seededFolder("popover-read")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    start.audioTracks = [EditLane(clips: [EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 6, timelineStart: 0)])]
    let project = try makeProject("PopoverRead.skycut", in: folder, state: start)
    let session = "edit-receipt-popover-read-\(UUID())"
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
    // The round: the music's head trimmed (no role, so it may carry words, and none are in the index).
    let router = AIToolRouter(lines: AICallLines())
    let music = String(project.state.audioTracks[0].clips[0].id.uuidString.prefix(8))
    let request = MCPBridge.Request(tool: MCPToolName.editClip.rawValue,
                                    arguments: ["project": .string(project.shortID), "clip_id": .string(music), "source_in": 1],
                                    client: "EditReceiptCheck", session: session)
    _ = await router.routeValidated(request, tool: .editClip, begin: { true })
    let round = AISession.shared.round(for: project)
    round.finishRound()
    guard RoundReceiptStore.showsReceipt(round, in: project) else {
        checks.require(false, "the round's receipt can be shown (its starting point saved)")
        return
    }
    let store = RoundReceiptStore.of(project)

    // Codex CXRCPT5 finding 6: the person changes the timeline while the open popover's read transcribes.
    recognizer.holds = true
    store.open(project)
    await until { recognizer.started == 1 }
    title(project, "Changed while it read")
    recognizer.holds = false
    await until { store.shown?.reading == false }
    checks.require(store.shown?.receipt != nil && store.shown?.after == project.state && recognizer.started == 2,
                   "a read frozen before the timeline changed is dropped and read again (\(recognizer.started) reads)")
    store.close()

    // The popover closes while its read transcribes: the transcription stops, and the next open reads again.
    title(project, "Changed again")
    recognizer.holds = true
    store.open(project)
    await until { recognizer.started == 3 }
    store.close()
    await until { recognizer.cancelled == 1 }
    checks.require(recognizer.cancelled == 1 && store.shown?.reading == false,
                   "closing the popover during a transcribing read stops its transcription (\(recognizer.cancelled) stopped)")
    store.open(project)
    checks.require(store.shown?.reading == true, "the next open reads again")
    await until { recognizer.started == 4 }
    recognizer.holds = false
    await until { store.shown?.reading == false }
    checks.require(recognizer.started == 4 && store.shown?.after == project.state,
                   "with a new read of the timeline as it is now (\(recognizer.started) reads)")
    store.close()
}

/// The receipt's recognition, stood in: it waits while `holds`, then finds nothing; a cancelled read stops it.
@MainActor
final class HeldRecognizer {
    var holds = false
    private(set) var started = 0
    private(set) var cancelled = 0

    func run() async throws -> [String: TranscriptCacheEntry] {
        started += 1
        do {
            while holds { try await Task.sleep(nanoseconds: 10_000_000) }
        } catch {
            cancelled += 1
            throw CancellationError()
        }
        return [:]
    }
}

/// Waits (up to 10 s) until `condition` holds.
@MainActor
func until(_ condition: () -> Bool) async {
    for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 25_000_000) }
}
