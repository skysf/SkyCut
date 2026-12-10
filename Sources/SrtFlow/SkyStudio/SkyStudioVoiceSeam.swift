import Foundation

// MARK: - Where to cut between two lines of one Sky Studio read (pure value)
//
// What it does (since 2026-12-10, docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md): given when the words were heard
// (this Mac's recognizer, or the voice model's own character times), finds the cut between two lines in the audio. The word times
// only say where to look. The recognizer folds the pause before a word into that word (a sentence's first word starts where the
// pause starts) and often ends the word before it 0.1–0.5 s early; a model's character times are exact at a word's start but can
// fold the pause after a comma into it ("等，" runs on to the end of the comma's pause).
// - Pauses are quiet runs of `minimumPause` or more (10 ms windows under `AIVoiceWords.silenceRMS`), measured whole, also past the
//   search window, from `from` (past the pause the previous cut used) to `to` (leaving the lines still to come their piece). A pause
//   only counts when the earlier line's last word sounds before it, where that word was heard: a comma pause the recognizer folded
//   into the start of that word has none (CXVO3), nor has what is left of the previous pause, so no line is left with silence only.
// - The search runs from the start of the earlier line's last word to the end of the later line's first word. The pause taken is
//   the one that ends nearest the later line's first word, the earliest of equals: the pause between two lines ends where the later
//   one starts. Never simply the longest: a comma pause folded into a boundary word can be longer (CXVO1). With a model's exact
//   times (`exactTimes`) a pause spanning the gap between the two words' times wins first and a pause ending within
//   `endTolerance` of the later word counts as at it (the pause is where the times say; a comma's time can run on past the
//   later line's first word, CXVO2). Not with this Mac's transcription: its times run early, so the gap often sits on the comma
//   pause before the earlier line's last word (CXVO3, CXVO4).
// - No pause: the cut goes in the quietest full 10 ms window there (nearest the gap between the words' times among equals), or,
//   with fewer than three windows to look at, in the middle of that gap; the seam says it had no pause, so the user is told to listen.
// Not: which words belong to which line (SkyStudioVoiceSplit), the estimate path's quiet window (SkyStudioVoiceSplit.quietBoundary).

struct SkyStudioVoiceSeam: Equatable {
    /// Where to cut (seconds into the batch).
    var cut: Double
    /// Where the pause the cut is in really ends: the next seam is searched after it. nil: no pause (`cut` is the quietest spot).
    var pauseEnd: Double?

    var withoutPause: Bool { pauseEnd == nil }

    /// The shortest quiet run that counts as the pause between two lines (seconds): longer than a stop's closure, shorter than a
    /// sentence pause; the same 0.1 s as cut_speech's `AISpeechCutPoints.minPause`.
    static let minimumPause = 0.1
    /// With exact times, how far a pause may end from the later line's first word and still count as ending at it (seconds): the
    /// 10 ms windows put a pause's end up to a window early.
    static let endTolerance = 0.05

    /// - Parameters:
    ///   - lastWord / firstWord: when the earlier line's last word and the later line's first word were heard.
    ///   - from / to: the earliest and the latest the cut may be.
    /// - Returns: nil when nothing is left to search (the caller tries a smaller piece, then refuses the batch).
    static func find(lastWord: (start: Double, end: Double), firstWord: (start: Double, end: Double), from: Double, to: Double,
                     exactTimes: Bool = false, samples: [Float], sampleRate: Double) -> SkyStudioVoiceSeam? {
        let lower = max(lastWord.start, from), upper = min(firstWord.end, to)
        guard upper > lower else { return nil }
        let seconds = { (sample: Int) in Double(sample) / sampleRate }
        let gap = min(lastWord.end, firstWord.start)...max(lastWord.end, firstWord.start)
        let scanned = windows(from: from, to: to, samples: samples, sampleRate: sampleRate)
        // The pause between two lines comes after the earlier line's last word, so that word sounds before it, where it was heard:
        // a comma pause folded into the start of that word (the recognizer's habit, "Ready, set, go.") has none, and neither has
        // what is left of the previous pause (CXVO1, CXVO3).
        let loud = scanned.filter { $0.rms >= AIVoiceWords.silenceRMS }.map(\.range)
        let pauses = quietRuns(scanned).filter { run in
            seconds(run.count) >= minimumPause && seconds(run.upperBound) > lower && seconds(run.lowerBound) < upper
                && loud.contains { seconds($0.upperBound) > lower && $0.upperBound <= run.lowerBound }
        }
        let spanning = exactTimes ? pauses.filter { seconds($0.lowerBound) <= gap.upperBound && seconds($0.upperBound) >= gap.lowerBound } : []
        let distance = { (run: Range<Int>) -> Double in
            let end = seconds(run.upperBound)
            let off = max(0, firstWord.start - end, end - firstWord.end)
            return exactTimes && off <= endTolerance ? 0 : off
        }
        if let pause = (spanning.isEmpty ? pauses : spanning).min(by: { (distance($0), $0.lowerBound) < (distance($1), $1.lowerBound) }) {
            return SkyStudioVoiceSeam(cut: seconds(pause.lowerBound + pause.count / 2), pauseEnd: seconds(pause.upperBound))
        }
        let near = min(max((gap.lowerBound + gap.upperBound) / 2, lower), upper)
        let chunk = max(1, Int(sampleRate * 0.01))
        let inside = scanned.filter { seconds($0.range.lowerBound) >= lower && seconds($0.range.upperBound) <= upper }
        let full = inside.filter { $0.range.count == chunk }
        let middle = { (window: (range: Range<Int>, rms: Float)) in seconds(window.range.lowerBound + window.range.count / 2) }
        guard full.count >= 3, let quietest = full.min(by: { $0.rms != $1.rms ? $0.rms < $1.rms : abs(middle($0) - near) < abs(middle($1) - near) }) else {
            return SkyStudioVoiceSeam(cut: near, pauseEnd: nil) // too little audio to measure: where the words' times meet
        }
        return SkyStudioVoiceSeam(cut: middle(quietest), pauseEnd: nil)
    }

    /// 10 ms windows between `lower` and `upper` (sample ranges) with their RMS; the last one may be shorter.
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
