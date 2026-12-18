import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - The receipt's transcription job: words for heard spans the index doesn't cover (plan section 5.1)
//
// What it covers: when heard media in the changed runs (removed material included) has no words in the project's index,
// the receipt transcribes exactly those source ranges on this Mac (macOS 26, Apple's speech recognizer; about 30 s per
// 10 minutes of speech on an M1) through the one transcription slot generate_subtitles and transcribe share, then writes the
// words into the project's word index under the frozen file's hash, only if that file is still the one read. The harvester
// runs trusted: no range of the old per-Mac cache counts (it can't prove the file is the same one), every missing range is
// recognized now and only that comes back; it still writes the cache as it always does, so transcribe, cut_speech and
// listen behave as before. On macOS 15–25 nothing is transcribed and the receipt says words need macOS 26 (a word index
// carried in from another Mac is still used).
// What it doesn't: the transcriber (TranscriptHarvester), the index's files (ProjectWordStore).

@MainActor
enum EditReceiptTranscription {
    /// Checks that must not download a speech model or wait for one turn it off (`SRTFLOW_RECEIPT_TRANSCRIBE=0`): the
    /// receipt then reports the missing words as unknown, as on macOS 15–25.
    nonisolated static var enabled: Bool { ProcessInfo.processInfo.environment["SRTFLOW_RECEIPT_TRANSCRIBE"] != "0" }

    /// Whether the one transcription slot is taken (checks stand in a busy slot without running a recognizer).
    static var slotIsBusy: () -> Bool = {
        if #available(macOS 26.0, *) { return TranscriptionTask.shared.isRunning }
        return false
    }

    /// The trusted recognition of `clips`, each one's words by fingerprint (checks stand in a recognizer that fails without
    /// running one, as they stand in a busy slot).
    static var recognize: ([SubtitleAudibleClips.SoundClip], (ExportCancellationToken) -> Void) async throws -> [String: TranscriptCacheEntry] = { clips, started in
        guard #available(macOS 26.0, *) else { return [:] }
        return try await TranscriptionTask.shared.transcribeOnly(clips: clips, sourceLocaleID: TranscriptionTask.autoDetectLocaleID,
                                                                 trusted: true, started: started).entries
    }

    /// Stretches of a file (its hash: the same bytes; its own seconds) whose language the recognizer couldn't tell: so little
    /// speech fails the same way every time (an undo brings back a clip whose edges each need a second of words), so it is not
    /// asked again in this run (acceptance 13.5 item 2: 4 s on every read after an undo). Their words stay unverified.
    private static var undetected: [String: [ClosedRange<Double>]] = [:]

    /// How filling went: a note when it could not fill everything, and whether reading again later can (only when the slot
    /// was busy): then the receipt keeps its baseline, so the next read compares the same change again. A recognizer that
    /// failed fails the same way next time: the note says so and the baseline moves on (Codex CXRCPT2 H).
    struct Outcome {
        var note: String?
        var retryable = false
    }

    /// Transcribes the missing spans and writes their words into the project's index. A cancelled receipt stops the run it
    /// started (and only that run) and throws CancellationError.
    static func fill(_ missing: [UnknownWords], before: TimelineState, after: TimelineState, beforeKeys: EditAssetKeys,
                     afterKeys: EditAssetKeys, projectURL: URL) async throws -> Outcome {
        guard #available(macOS 26.0, *) else {
            return Outcome(note: "Words for \(missing.count) heard stretch(es) are missing and transcribing needs macOS 26 on this Mac: cuts were judged by sound only.")
        }
        guard TranscriptionTask.speechIsAvailable() else {
            return Outcome(note: "Speech transcription is not available on this Mac: words are unverified.")
        }
        var sounds: [Found] = []
        for span in missing {
            let (state, keys) = span.side == "before" ? (before, beforeKeys) : (after, afterKeys)
            guard let found = sound(for: span, in: state, keys: keys) else { continue }
            sounds.append(found)
        }
        guard !sounds.isEmpty else { return Outcome() }
        func window(_ found: Found) -> ClosedRange<Double> {   // in the identity's seconds (an upscaled clip's are its original's)
            (found.sound.sourceStart + found.offset)...(found.sound.sourceStart + found.sound.sourceDuration + found.offset)
        }
        // Detection listens to the batch (its longest stretch): only a batch of nothing but stretches that failed is skipped.
        let failed = undetected
        guard !sounds.allSatisfy({ found in
            (failed[found.hash] ?? []).contains { $0.lowerBound <= window(found).lowerBound + 1e-3 && window(found).upperBound <= $0.upperBound + 1e-3 }
        }) else {
            return Outcome(note: "Transcribing the missing words failed before (\(LanguageUndetectedError().localizedDescription)): "
                + "they stay unverified; transcribe those files with a language to check them.")
        }
        guard !slotIsBusy() else {
            return Outcome(note: "SkyCut is transcribing something else, so \(sounds.count) heard stretch(es) have no words yet: "
                + "read the changes again later; the comparison stays the same until they are in.", retryable: true)
        }
        do {
            // Trusted: every missing range is recognized now (the per-Mac cache can't prove it is of this very file), and only
            // what was recognized now comes back. Cancelling the receipt stops this run, never another one started since.
            let owner = TokenBox()
            let clips = sounds.map(\.sound)
            let entries = try await withTaskCancellationHandler {
                try await recognize(clips) { owner.token = $0 }
            } onCancel: {
                Task { @MainActor in if let token = owner.token { TranscriptionTask.shared.cancel(owning: token) } }
            }
            try Task.checkCancellation()
            let store = ProjectWordStore.forProject(projectURL)
            var kept: [String] = []
            for found in sounds {
                guard let entry = entries[found.sound.fingerprint] else { continue }
                // Stored under the frozen file's hash only if that file is still the one read.
                guard await Task.detached(priority: .utility, operation: { EditAssetKeys.Identity.of(found.media) }).value == found.identity else {
                    kept.append("\(found.media.lastPathComponent) changed while it was transcribed")
                    continue
                }
                var words = ProjectWordFile.Entry(entry)
                words.covered = words.covered.map { SourceRange(start: $0.start + found.offset, end: $0.end + found.offset) }
                words.words = words.words.map { TimedWord(text: $0.text, start: $0.start + found.offset, end: $0.end + found.offset,
                                                          confidence: $0.confidence) }
                if case .kept(let why) = await store.merge(words, hash: found.hash) { kept.append(why) }
            }
            return Outcome(note: kept.isEmpty ? nil : "New words were not stored: " + kept.joined(separator: "; "))
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            if error is LanguageUndetectedError { for found in sounds { undetected[found.hash, default: []].append(window(found)) } }
            // Only a busy slot is worth reading again for (above); a recognizer that failed (no language detected, nothing
            // readable, no model) fails the same way next time: say so and move on, never hold the baseline on it (CXRCPT2 H).
            return Outcome(note: "Transcribing the missing words failed (\(error.localizedDescription)): they stay unverified; "
                + "transcribe those files with a language to check them.", retryable: false)
        }
    }

    /// The run's token, set when it starts (on the main actor) and read when the receipt is cancelled.
    private final class TokenBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: ExportCancellationToken?
        var token: ExportCancellationToken? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    /// One missing span as the transcriber reads it, and what its words are stored under.
    private struct Found {
        var sound: SubtitleAudibleClips.SoundClip
        var offset: Double
        var hash: String
        /// The media file the hash is of, and its identity as the side was frozen: the words are stored only if it still is.
        var media: URL
        var identity: EditAssetKeys.Identity?
    }

    /// The transcriber's view of one missing span: the clip of that media on that side (its fingerprint, so this Mac's cache
    /// is shared with transcribe), narrowed to the span in the clip's own file seconds.
    private static func sound(for span: UnknownWords, in state: TimelineState, keys: EditAssetKeys) -> Found? {
        guard span.asset.hasPrefix("sha256:") else { return nil }
        for clip in state.allClips {
            let key = keys.key(for: clip)
            guard key.asset == span.asset, let media = EditAssetKeys.media(of: clip),
                  var sound = SubtitleAudibleClips.soundClips(in: state, only: [clip.id]).first else { continue }
            sound.sourceStart = max(0, span.source.start - key.offset)
            sound.sourceDuration = span.source.duration
            sound.timelineStart = 0
            sound.speed = 1
            return Found(sound: sound, offset: key.offset, hash: String(span.asset.dropFirst(7)), media: media.url,
                         identity: keys.identities[media.url.standardizedFileURL.path])
        }
        return nil
    }
}
