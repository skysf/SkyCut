import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - The receipt's transcription job: words for heard spans the index doesn't cover (plan section 5.1)
//
// What it covers: when heard media in the changed runs (removed material included) has no words in the project's index,
// the receipt transcribes exactly those source ranges on this Mac (macOS 26, Apple's speech recognizer; about 30 s per
// 10 minutes of speech on an M1) through the one transcription slot generate_subtitles and transcribe share, then writes the
// words into the project's word index. The harvester writes this Mac's transcript cache as it always does, so transcribe,
// cut_speech and listen behave as before. On macOS 15–25 nothing is transcribed and the receipt says words need macOS 26
// (a word index carried in from another Mac is still used). The old cache is never read here: it can't prove the file is
// the same one.
// What it doesn't: the transcriber (TranscriptHarvester), the index's files (ProjectWordStore).

@MainActor
enum EditReceiptTranscription {
    /// Checks that must not download a speech model or wait for one turn it off (`SRTFLOW_RECEIPT_TRANSCRIBE=0`): the
    /// receipt then reports the missing words as unknown, as on macOS 15–25.
    nonisolated static var enabled: Bool { ProcessInfo.processInfo.environment["SRTFLOW_RECEIPT_TRANSCRIBE"] != "0" }

    /// Transcribes the missing spans and writes their words into the project's index. Returns a note when it could not.
    static func fill(_ missing: [UnknownWords], before: TimelineState, after: TimelineState, beforeKeys: EditAssetKeys,
                     afterKeys: EditAssetKeys, projectURL: URL) async -> String? {
        guard #available(macOS 26.0, *) else {
            return "Words for \(missing.count) heard stretch(es) are missing and transcribing needs macOS 26 on this Mac: cuts were judged by sound only."
        }
        guard SpeechTranscriptionService.isAvailable else { return "Speech transcription is not available on this Mac: words are unverified." }
        var sounds: [(sound: SubtitleAudibleClips.SoundClip, offset: Double, hash: String)] = []
        for span in missing {
            let (state, keys) = span.side == "before" ? (before, beforeKeys) : (after, afterKeys)
            guard let found = sound(for: span, in: state, keys: keys) else { continue }
            sounds.append(found)
        }
        guard !sounds.isEmpty else { return nil }
        let task = TranscriptionTask.shared
        guard !task.isRunning else {
            return "SkyCut is transcribing something else, so \(sounds.count) heard stretch(es) have no words yet: read the changes again later."
        }
        do {
            let harvest = try await task.transcribeOnly(clips: sounds.map(\.sound), sourceLocaleID: TranscriptionTask.autoDetectLocaleID)
            let store = ProjectWordStore.forProject(projectURL)
            var kept: [String] = []
            for found in sounds {
                guard let entry = harvest.entries[found.sound.fingerprint] else { continue }
                var words = ProjectWordFile.Entry(entry)
                words.covered = words.covered.map { SourceRange(start: $0.start + found.offset, end: $0.end + found.offset) }
                words.words = words.words.map { TimedWord(text: $0.text, start: $0.start + found.offset, end: $0.end + found.offset,
                                                          confidence: $0.confidence) }
                if case .kept(let why) = await store.merge(words, hash: found.hash) { kept.append(why) }
            }
            return kept.isEmpty ? nil : "New words were not stored: " + kept.joined(separator: "; ")
        } catch {
            return "Transcribing the missing words failed (\(error.localizedDescription)): they are unverified."
        }
    }

    /// The transcriber's view of one missing span: the clip of that media on that side (its fingerprint, so this Mac's cache
    /// is shared with transcribe), narrowed to the span in the clip's own file seconds.
    private static func sound(for span: UnknownWords, in state: TimelineState, keys: EditAssetKeys)
        -> (sound: SubtitleAudibleClips.SoundClip, offset: Double, hash: String)? {
        guard span.asset.hasPrefix("sha256:") else { return nil }
        for clip in state.allClips {
            let key = keys.key(for: clip)
            guard key.asset == span.asset, var sound = SubtitleAudibleClips.soundClips(in: state, only: [clip.id]).first else { continue }
            sound.sourceStart = max(0, span.source.start - key.offset)
            sound.sourceDuration = span.source.duration
            sound.timelineStart = 0
            sound.speed = 1
            return (sound, key.offset, String(span.asset.dropFirst(7)))
        }
        return nil
    }
}
