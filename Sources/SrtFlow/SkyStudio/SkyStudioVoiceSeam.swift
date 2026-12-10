import Foundation

// MARK: - Where to cut between two lines of one Sky Studio read (pure value)
//
// What it does (since 2026-12-10, docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md): given when this Mac's recognizer
// heard the earlier line's last word and the later line's first word, finds the cut in the audio. The word times only say where to
// look: the recognizer folds the pause before a word into that word (a sentence's first word starts where the pause starts) and
// often ends the word before it 0.1–0.5 s early, so the gap between the two words' times sits before the real pause, usually inside
// the last word.
// - The pause is searched from the start of the earlier line's last word to the end of the later line's first word, after the pause
//   the previous cut used (two cuts never share one pause: a one-word line between them would be left with silence only).
// - Of the quiet runs of `minimumPause` there (10 ms windows under `AIVoiceWords.silenceRMS`), the cut takes the one that ends
//   nearest the later line's first word, the earliest of equals: the pause between two lines ends where the later one starts. Not
//   the longest: a comma pause the recognizer folded into the earlier line's last word ("Ready, set, go.") can be longer than the
//   pause between the lines, and its end is a word before.
// - With no such run, the cut goes in the quietest 10 ms there (nearest the recognizer's boundary among equals) and the seam says it
//   had no pause, so the user is told to listen.
// Not: which words belong to which line (SkyStudioVoiceSplit), the estimate path's quiet window (SkyStudioVoiceSplit.quietBoundary).

struct SkyStudioVoiceSeam: Equatable {
    /// Where to cut (seconds into the batch).
    var cut: Double
    /// The end of the pause the cut is in: the next seam is searched after it. nil: no pause (`cut` is the quietest spot).
    var pauseEnd: Double?

    var withoutPause: Bool { pauseEnd == nil }

    /// The shortest quiet run that counts as the pause between two lines (seconds): longer than a stop's closure, shorter than a
    /// sentence pause; the same 0.1 s as cut_speech's `AISpeechCutPoints.minPause`.
    static let minimumPause = 0.1

    /// - Parameters:
    ///   - lastWord / firstWord: when the recognizer heard the earlier line's last word and the later line's first word.
    ///   - from / to: the earliest and the latest the cut may be (past the previous pause, leaving the lines still to come their piece).
    /// - Returns: nil when nothing is left to search (the caller refuses the batch, as for words that do not match).
    static func find(lastWord: (start: Double, end: Double), firstWord: (start: Double, end: Double), from: Double, to: Double,
                     samples: [Float], sampleRate: Double) -> SkyStudioVoiceSeam? {
        let lower = max(lastWord.start, from)
        let upper = min(firstWord.end, to)
        guard upper > lower else { return nil }
        let scanned = windows(from: lower, to: upper, samples: samples, sampleRate: sampleRate)
        let seconds = { (sample: Int) in Double(sample) / sampleRate }
        let pauses = quietRuns(scanned).filter { seconds($0.count) >= minimumPause }
        let distance = { (end: Double) in max(0, firstWord.start - end, end - firstWord.end) }
        if let pause = pauses.min(by: { (distance(seconds($0.upperBound)), $0.lowerBound) < (distance(seconds($1.upperBound)), $1.lowerBound) }) {
            return SkyStudioVoiceSeam(cut: seconds(pause.lowerBound + pause.count / 2), pauseEnd: seconds(pause.upperBound))
        }
        let near = min(max((lastWord.end + firstWord.start) / 2, lower), upper)
        let middle = { (window: (range: Range<Int>, rms: Float)) in seconds(window.range.lowerBound + window.range.count / 2) }
        guard let quietest = scanned.min(by: { $0.rms != $1.rms ? $0.rms < $1.rms : abs(middle($0) - near) < abs(middle($1) - near) }) else {
            return SkyStudioVoiceSeam(cut: (lower + upper) / 2, pauseEnd: nil) // shorter than one sample
        }
        return SkyStudioVoiceSeam(cut: middle(quietest), pauseEnd: nil)
    }

    /// 10 ms windows between `lower` and `upper` (sample ranges) with their RMS.
    static func windows(from lower: Double, to upper: Double, samples: [Float], sampleRate: Double) -> [(range: Range<Int>, rms: Float)] {
        let chunk = max(1, Int(sampleRate * 0.01))
        let begin = min(samples.count, max(0, Int(ceil(lower * sampleRate))))
        let end = min(samples.count, max(begin, Int(floor(upper * sampleRate))))
        var result: [(range: Range<Int>, rms: Float)] = []
        var cursor = begin
        while cursor < end {
            let stop = min(end, cursor + chunk)
            var power: Float = 0
            for index in cursor..<stop { power += samples[index] * samples[index] }
            result.append((cursor..<stop, (power / Float(stop - cursor)).squareRoot()))
            cursor = stop
        }
        return result
    }

    /// The runs of windows under the silence gate (sample ranges), in order.
    static func quietRuns(_ windows: [(range: Range<Int>, rms: Float)]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var run: Range<Int>?
        for window in windows {
            if window.rms < AIVoiceWords.silenceRMS {
                run = (run?.lowerBound ?? window.range.lowerBound)..<window.range.upperBound
            } else if let finished = run {
                runs.append(finished)
                run = nil
            }
        }
        if let run { runs.append(run) }
        return runs
    }
}
