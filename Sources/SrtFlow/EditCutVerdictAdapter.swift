import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - The edit receipt's cuts, judged by the cut judge (docs/plans/2026-12-17-edit-receipt.md sections 4.4, 4.5)
//
// What it covers: each side of each new cut, judged exactly as `cut_speech` and `listen cuts=true` judge one, so the three
// never disagree: the sound's whole-file levels and the frozen revision's words (`AISpeechHearing`), the verdict on the
// original position (`AICutCheck.side`), then speech evidence (`AICutCheck.speechJudged`, as inspect_video). The suggestion is
// the judge's own (frame-aligned there). And the click hint's input: the loudest sample in the 5 ms next to the edge, from the
// finest level of the same peaks the judge read (64-sample buckets of the source's own samples). The peaks must be of the
// file version the "after" side was frozen with (WaveformStore stamps each reading). A side that can't be measured (no
// sound, levels still reading or unreadable, another version of the file) is "unverified", never clean.
// What it doesn't: which cuts (EditCuts.exposed), the click rule (EditCuts.clickHint), the judge itself (AICutCheck).

/// Not on the main actor: the levels, the judge's points over a whole file and each verdict are computed on the caller's
/// background thread; only the waveform request hops to the main actor (AISpeechCutTool) and back.
enum EditCutVerdictAdapter {
    /// Fills every cut side's verdict and level. `after` is the timeline the cuts are on; `words` the frozen revision; reading a
    /// file's levels waits until `deadline` at most.
    static func judge(_ cuts: [EditCut], after: TimelineState, words: WordRevision, keys: EditAssetKeys,
                      clickWindow: Double, deadline: Date) async -> [EditCut] {
        guard !cuts.isEmpty else { return [] }   // no evidence to build when nothing is judged (a read with nothing new)
        let frame = after.frameRate.secondsPerFrame
        let subtitles = AIInspectionSpeech.subtitled(in: after)
        var heard: [URL: Heard] = [:]
        var result: [EditCut] = []
        for var cut in cuts {
            for end in [AISpeechCutPoints.Side.end, .start] {
                guard var side = end == .end ? cut.outgoing : cut.incoming else { continue }
                guard let clip = UUID(uuidString: side.clip).flatMap(after.clip(with:)) else {
                    side.verdict = CutVerdict(kind: .unverified, why: "the clip is not on the timeline")
                    assign(side, end, to: &cut)
                    continue
                }
                if heard[clip.sourceURL] == nil {
                    heard[clip.sourceURL] = await hear(clip, words: wordsOf(clip, words, keys), keys: keys, deadline: deadline)
                }
                (side.verdict, side.levelDB) = verdict(side, end: end, clip: clip, heard: heard[clip.sourceURL] ?? .unheard("not read"),
                                                       words: wordsOf(clip, words, keys), subtitles: subtitles[clip.sourceURL],
                                                       frame: frame, keys: keys, clickWindow: clickWindow)
                assign(side, end, to: &cut)
            }
            result.append(cut)
        }
        return result
    }

    private static func assign(_ side: CutSide, _ end: AISpeechCutPoints.Side, to cut: inout EditCut) {
        if end == .end { cut.outgoing = side } else { cut.incoming = side }
    }

    /// A file heard once: its peaks and the judge's points on its source seconds; or why it could not be.
    private enum Heard {
        case points(AISpeechCutPoints, WaveformPeaks)
        case unheard(String)
    }

    /// The frozen revision's words of this clip's media, in the clip's own file seconds (an upscaled clip's words are its
    /// original's: shifted back by the offset).
    private static func wordsOf(_ clip: EditClip, _ words: WordRevision, _ keys: EditAssetKeys) -> [TimedWord]? {
        let key = keys.key(for: clip)
        guard let asset = words.assets[key.asset] else { return nil }
        return asset.words.map { TimedWord(text: $0.text, start: $0.start - key.offset, end: $0.end - key.offset, confidence: $0.confidence) }
    }

    /// The file's levels, read from the version of the file the "after" side was frozen with: a reading of an older version
    /// is dropped and read again once; still another version (the file changed since the freeze) is unheard.
    /// The reading itself says which version of the file it is (`WaveformPeaks.fileIdentity`); one that doesn't match the
    /// frozen identity, or a file with no frozen identity, is never trusted (Codex CXRCPT2 I).
    private static func hear(_ clip: EditClip, words: [TimedWord]?, keys: EditAssetKeys, deadline: Date) async -> Heard {
        guard let frozen = keys.identities[clip.sourceURL.standardizedFileURL.path]?.objectKey else {
            return .unheard("SkyCut has no record of which version of this clip's file the changes were frozen with")
        }
        var heard = await levels(of: clip, words: words, deadline: deadline)
        if case .points(_, let peaks) = heard, peaks.fileIdentity != frozen {
            await WaveformStore.shared.forget(clip.sourceURL)   // an older reading: read this version once more
            heard = await levels(of: clip, words: words, deadline: deadline)
        }
        if case .points(_, let peaks) = heard, peaks.fileIdentity != frozen {
            return .unheard("this clip's file changed since the changes were frozen: its levels can't be trusted")
        }
        return heard
    }

    private static func levels(of clip: EditClip, words: [TimedWord]?, deadline: Date) async -> Heard {
        switch await AISpeechCutTool.wholeFile(of: clip, until: deadline) {
        case .unreadable: return .unheard("unreadable: SkyCut could not read this clip's audio")
        case .reading: return .unheard("still reading this file's audio")
        case .ready(let peaks):
            let levels = AIAudioLevels.windows(peaks, from: 0, to: peaks.duration)
            guard !levels.isEmpty else { return .unheard("no audio in this clip's file") }
            return .points(AISpeechHearing(levels: levels, transcript: words).points(silenceDB: nil), peaks)
        }
    }

    /// One side: the judge's verdict on the original position, and the level next to the edge.
    private static func verdict(_ side: CutSide, end: AISpeechCutPoints.Side, clip: EditClip, heard: Heard, words: [TimedWord]?,
                                subtitles: AIInspectionSpeech.Subtitled?, frame: Double, keys: EditAssetKeys,
                                clickWindow: Double) -> (CutVerdict, Double?) {
        guard case .points(let points, let peaks) = heard else {
            if case .unheard(let reason) = heard { return (CutVerdict(kind: .unverified, why: reason), nil) }
            return (CutVerdict(kind: .unverified), nil)
        }
        // The side's position in the clip's own mapping (the engine's seam rule may have moved a sound by a few ms).
        let source = side.sourceTime - keys.key(for: clip).offset
        let at = clip.timelineTime(atSource: source)
        // In a pause only when inside one: the snapping tolerance cut_speech and listen use (a level window) lets a cut 36 ms
        // into a loud word pass as "in pause" (Codex CXRCPT2 G); here the judge goes on to what is really there.
        let judged = AICutCheck.speechJudged(AICutCheck.side(of: clip, end: end, at: at, sound: clip, points: points, frame: frame,
                                                             pauseTolerance: 0),
                                             sound: clip, words: words, subtitles: subtitles, tolerance: frame).side
        var verdict = value(judged, end: end)
        // For the receipt's fixes: whether the suggestion (frame-aligned, the clip's own seconds) is inside a measured pause, and
        // where it is in the media identity's seconds.
        if let suggested = judged.suggestedSource {
            verdict.suggestedInPause = points.pauses?.contains { suggested >= $0.lowerBound && suggested <= $0.upperBound } ?? false
            verdict.suggestedMediaTime = suggested + keys.key(for: clip).offset
        }
        return (verdict, level(peaks, around: source, before: end == .end, window: clickWindow))
    }

    /// The judge's side as the receipt's verdict; its suggestion named for the end it moves (source_in at a head,
    /// source_out at a tail), as cut_speech and listen cuts=true name it.
    static func value(_ side: AICutCheck.Side, end: AISpeechCutPoints.Side) -> CutVerdict {
        var verdict: CutVerdict
        switch side.verdict {
        case .inPause: verdict = CutVerdict(kind: .inPause)
        case .quietSpot: verdict = CutVerdict(kind: .quietSpot, why: "no full pause within reach: the quietest moment between two words")
        case .onSpeech(let word, let why):
            verdict = CutVerdict(kind: .onSpeech, word: word?.trimmingCharacters(in: .whitespacesAndNewlines), why: why)
        case .onSound(let checked):
            verdict = CutVerdict(kind: .onSound, why: checked ? "sound plays here, but no word is there"
                                 : "sound plays here and this clip has no words: transcribe it to know whether it is speech")
        case .fileEdge: verdict = CutVerdict(kind: .fileEdge)
        case .unheard(let reason): verdict = CutVerdict(kind: .unverified, why: reason)
        }
        verdict.suggestedAt = side.suggestedAt
        if end == .start { verdict.suggestedSourceIn = side.suggestedSource } else { verdict.suggestedSourceOut = side.suggestedSource }
        return verdict
    }

    /// The loudest sample (dBFS) in `window` seconds of the file next to `source`: before it for an outgoing side, after it
    /// for an incoming one. nil where the peaks have no data.
    static func level(_ peaks: WaveformPeaks, around source: Double, before: Bool, window: Double) -> Double? {
        let rate = peaks.sampleRate
        guard rate > 0 else { return nil }
        let edge = Int((source * rate).rounded())
        let span = max(1, Int((window * rate).rounded()))
        let from = before ? max(0, edge - span) : max(0, edge), to = before ? max(0, edge) : edge + span
        guard let extremes = peaks.extremes(channel: nil, from: from, to: to, level: 0) else { return nil }
        let peak = max(abs(Double(extremes.min)), abs(Double(extremes.max)))
        return peak > 0 ? 20 * log10(peak) : -120
    }
}
