import Foundation
import SrtFlowCore

// Where a batch read by Sky Studio is cut back into its lines (SkyStudioVoiceSplit, since 2026-12-10,
// docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md). The words here are shaped like this Mac's recognizer gives them:
// back to back, the pause before a sentence folded into its first word, the sentence before it ending early. The audio is
// built from the levels measured in the user's voiceover (speech, a stop's closure inside a word, the pause between sentences).
// Until then the cut went in the middle of the 0–0.12 s gap between the two word times, inside the last word.
// - the cut lands in the pause, whichever word the recognizer folded it into, and a closure inside the last word does not win;
// - a line's words go with it by text: the next line's first word, which starts before the cut, stays with the next line;
// - no pause where two lines meet: the cut is at the quietest spot between their words and the slice says so;
// - a one-word line between two others; slices saved before 2026-12-10 still decode and still find their words by time.

func runVoiceSeamChecks() {
    foldedPauseChecks()
    pauseAtWordEndChecks()
    noPauseChecks()
    oneWordLineChecks()
    savedSliceChecks()
}

/// Samples at 1 kHz (10 samples per 10 ms window): speech is a tone with an RMS around 0.07, silence about 0.0004,
/// both far from the split's silence gate (RMS 0.003).
private func audio(_ duration: Double, speech: [ClosedRange<Double>], quieter: [ClosedRange<Double>: Float] = [:]) -> [Float] {
    (0..<Int(duration * 1000)).map { index in
        let time = Double(index) / 1000
        let level = quieter.first { $0.key.contains(time) }?.value ?? (speech.contains { $0.contains(time) } ? 0.1 : 0.0005)
        return level * Float(sin(Double(index) * 0.9))
    }
}

private func heard(_ words: [(String, Double, Double)]) -> [TimedWord] {
    words.map { TimedWord(text: $0.0, start: $0.1, end: $0.2) }
}

private func slices(_ lines: [String], _ words: [TimedWord], _ samples: [Float]) -> [SkyStudioVoiceSplit.Slice]? {
    do {
        let batch = try SkyStudioVoiceBatch.make(lines: lines, limit: 800, pack: true)[0]
        return try SkyStudioVoiceSplit.slices(batch, words: words, samples: samples, sampleRate: 1000)
    } catch {
        check(false, "\(lines) splits: \(error)")
        return nil
    }
}

/// The seam at the user's "…they can get damaged." | "Here's the surprising part." (frog narration, 2026-12-10): the recognizer
/// ended "damaged." at 31.32 and started "Here's" at 31.38, while "damaged" sounded until 31.73 and the pause ran 31.74–32.15.
/// Same shape, moved to the start of a file.
private func foldedPauseChecks() {
    let samples = audio(4, speech: [0.3...1.24, 1.26...1.73, 2.15...3.6])
    let words = heard([("They", 0, 0.42), (" can", 0.42, 0.6), (" get", 0.6, 1.02), (" damaged.", 1.02, 1.32),
                       (" Here's", 1.38, 2.28), (" the", 2.28, 2.34), (" surprising", 2.34, 2.7), (" part.", 2.7, 3.1)])
    guard let cut = slices(["They can get damaged.", "Here's the surprising part."], words, samples), cut.count == 2 else { return }
    check(cut[0].end > 1.74 && cut[0].end < 2.14,
          "the cut lands in the pause the recognizer folded into the next line's first word, not inside \"damaged\" (got \(cut[0].end))")
    checkEqual(cut[0].end, cut[1].start, "no sample lost or doubled at the seam")
    check(cut[1].startsWithoutPause == nil && cut[0].startsWithoutPause == nil, "a seam with a pause is not flagged")
    checkEqual(cut[0].words, [0, 1, 2, 3], "the earlier line keeps its own words")
    checkEqual(cut[1].words, [4, 5, 6, 7], "the later line keeps its first word, although the recognizer starts it before the cut")
    checkEqual(SkyStudioVoiceSplit.words(of: cut[1], in: words).map(\.text), [" Here's", " the", " surprising", " part."],
               "a slice's words are its line's, by text")
    checkEqual(SkyStudioVoiceSplit.words(of: cut[0], in: words).map(\.text), ["They", " can", " get", " damaged."],
               "the next line's first word, which starts before the cut, does not leak into the earlier line's subtitles")
}

/// The recognizer can also fold the pause into the end of the earlier line's last word ("days." past its pause).
private func pauseAtWordEndChecks() {
    let samples = audio(3.5, speech: [0.2...1.45, 1.8...3.2])
    let words = heard([("An", 0.2, 0.4), (" average", 0.4, 0.9), (" days.", 0.9, 1.95), (" All", 2.0, 2.1), (" survived.", 2.1, 3.2)])
    guard let cut = slices(["An average days.", "All survived."], words, samples), cut.count == 2 else { return }
    check(cut[0].end > 1.45 && cut[0].end < 1.8, "a pause folded into the earlier line's last word is found too (got \(cut[0].end))")
}

/// Two lines read without a pause, the way a voice may run a line on into the next.
private func noPauseChecks() {
    let words = heard([("One", 0.2, 0.6), (" two", 0.6, 1.0), (" three", 1.0, 1.48), (" four", 1.48, 1.9), (" five", 1.9, 2.3), (" six", 2.3, 2.8)])
    let dip = audio(3, speech: [0.2...1.5, 1.54...2.8])
    if let cut = slices(["One two three", "four five six"], words, dip), cut.count == 2 {
        check(cut[0].end >= 1.5 && cut[0].end <= 1.54, "with only a short dip between the lines, the cut is in the dip (got \(cut[0].end))")
        checkEqual(cut[1].startsWithoutPause, true, "a seam without a pause is flagged so the user is told to listen")
    }
    let none = audio(3, speech: [0.2...2.8], quieter: [1.7...1.709: 0.02])
    if let cut = slices(["One two three", "four five six"], words, none), cut.count == 2 {
        check(cut[0].end >= 1.7 && cut[0].end < 1.71,
              "with no quiet at all, the cut is at the quietest spot between the two words, not between their times (got \(cut[0].end))")
        checkEqual(cut[1].startsWithoutPause, true, "and that seam is flagged")
    }
}

/// A one-word line between two others: both pauses are folded into the next lines' first words.
private func oneWordLineChecks() {
    let samples = audio(3, speech: [0.1...0.9, 1.3...1.6, 2.0...2.8])
    let words = heard([("First", 0, 0.5), (" line.", 0.5, 0.86), (" Wow.", 0.92, 1.62), (" Last", 1.68, 2.4), (" line.", 2.4, 2.8)])
    guard let cut = slices(["First line.", "Wow.", "Last line."], words, samples), cut.count == 3 else { return }
    check(cut[0].end > 0.9 && cut[0].end < 1.3 && cut[1].end > 1.6 && cut[1].end < 2.0,
          "each cut of a one-word line lands in its own pause (got \(cut[0].end), \(cut[1].end))")
    checkEqual(cut.map(\.words), [[0, 1], [2], [3, 4]], "each line keeps its words")
}

/// Slices saved in recovery records before 2026-12-10 have neither field: they decode, and their words are found by time.
private func savedSliceChecks() {
    let json = Data(#"{"part": {"line": 0, "text": "Hello world."}, "start": 0.5, "end": 2}"#.utf8)
    guard let slice = try? JSONDecoder().decode(SkyStudioVoiceSplit.Slice.self, from: json) else {
        check(false, "a slice saved before 2026-12-10 still decodes")
        return
    }
    check(slice.words == nil && slice.startsWithoutPause == nil, "an old slice has no word list and no seam flag")
    let words = heard([("Hi", 0, 0.4), (" Hello", 0.6, 1), (" world.", 1, 1.8), (" Next", 2.1, 2.5)])
    checkEqual(SkyStudioVoiceSplit.words(of: slice, in: words).map(\.text), [" Hello", " world."], "an old slice finds its words by time, as before")
}
