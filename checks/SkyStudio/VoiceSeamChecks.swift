import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// Where a batch read by Sky Studio is cut back into its lines (SkyStudioVoiceSplit and SkyStudioVoiceSeam, since 2026-12-10,
// docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md). The words are shaped the way this Mac's recognizer gives them:
// back to back, the pause before a word folded into that word, the sentence before a pause ending early. The audio is built from
// the levels measured in the user's narration: speech, a stop's closure inside a word, the pauses between and inside sentences.
// Until then the cut went in the middle of the 0–0.12 s gap between two word times, inside the last word. These pin:
// - the cut lands in the pause, whichever word the recognizer folded it into; a closure inside the last word does not win;
// - a comma pause folded into the earlier line's last word loses to the pause between the lines, even when it is longer (CXVO1);
// - two cuts never share one pause: a one-word line keeps its word when the pause after it is short (CXVO1);
// - a line's words go with it by text: the next line's first word stays there, also when it is heard as "\nGo" or shares its times
//   with a lone "!" (CXVO1);
// - no pause: the cut goes in the quietest 10 ms (not the longest quiet run under 0.1 s) and the seam is flagged;
// - a 90 ms batch and word times that overlap still split (paid audio never gets stuck); old slices still decode and use time;
// - the report: only seams between two lines, and the listening step stays in get_job after the lines are in;
// - CXVO2: exact times with a comma pause folded into the later line's first word, a one-word line whose times end inside the
//   pause before it, canonically equal text, another tiny batch, a stray word sharing a word's times, a short last window.

func runVoiceSeamChecks() {
    foldedPauseChecks()
    pauseAtWordEndChecks()
    commaPauseChecks()
    oneWordLineChecks()
    noPauseChecks()
    shortAndOverlappingChecks()
    wordOwnerChecks()
    secondRoundChecks()
    savedSliceChecks()
    reportChecks()
}

/// Samples at 1 kHz (10 samples per 10 ms window): speech is a tone with an RMS around 0.07, silence about 0.0004, both far from
/// the split's silence gate (RMS 0.003); `levels` sets other levels over given spans.
private func audio(_ duration: Double, speech: [ClosedRange<Double>], levels: [ClosedRange<Double>: Float] = [:]) -> [Float] {
    (0..<Int((duration * 1000).rounded())).map { index in
        let time = Double(index) / 1000
        let level = levels.first { $0.key.contains(time) }?.value ?? (speech.contains { $0.contains(time) } ? 0.1 : 0.0005)
        return level * Float(sin(Double(index) * 0.9))
    }
}

private func heard(_ words: [(String, Double, Double)]) -> [TimedWord] {
    words.map { TimedWord(text: $0.0, start: $0.1, end: $0.2) }
}

/// The batch's slices; nil (after a failed check) when it throws or gives another count than `lines`. `exact`: the words are a
/// model's own times (Eleven), not this Mac's transcription.
private func slices(_ lines: [String], _ words: [TimedWord], _ samples: [Float], exact: Bool = false) -> [SkyStudioVoiceSplit.Slice]? {
    do {
        let batch = try SkyStudioVoiceBatch.make(lines: lines, limit: 800, pack: true)[0]
        let cut = try SkyStudioVoiceSplit.slices(batch, words: words, samples: samples, sampleRate: 1000, exactTimes: exact)
        checkEqual(cut.count, lines.count, "\(lines) splits into one slice per line")
        return cut.count == lines.count ? cut : nil
    } catch {
        check(false, "\(lines) splits: \(error)")
        return nil
    }
}

/// The user's "…they can get damaged." | "Here's the surprising part." (frog narration, 2026-12-10): the recognizer ended "damaged."
/// at 31.32 and started "Here's" at 31.38, while "damaged" sounded until 31.73 and the pause ran 31.74–32.15. Same shape, moved.
private func foldedPauseChecks() {
    let samples = audio(4, speech: [0.3...1.24, 1.26...1.73, 2.15...3.6])
    let words = heard([("They", 0, 0.42), (" can", 0.42, 0.6), (" get", 0.6, 1.02), (" damaged.", 1.02, 1.32),
                       (" Here's", 1.38, 2.28), (" the", 2.28, 2.34), (" surprising", 2.34, 2.7), (" part.", 2.7, 3.1)])
    guard let cut = slices(["They can get damaged.", "Here's the surprising part."], words, samples) else { return }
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
    guard let cut = slices(["An average days.", "All survived."], words, samples) else { return }
    check(cut[0].end > 1.45 && cut[0].end < 1.8, "a pause folded into the earlier line's last word is found too (got \(cut[0].end))")
}

/// "Ready, set, go." | "Next step.": the comma pause before "go" (folded into it) is longer than the pause between the lines.
private func commaPauseChecks() {
    let samples = audio(3, speech: [0.2...0.8, 1.35...1.65, 1.9...2.8])
    let words = heard([("Ready,", 0.2, 0.5), (" set,", 0.5, 0.8), (" go.", 0.8, 1.8), (" Next", 1.8, 2.2), (" step.", 2.2, 2.8)])
    if let cut = slices(["Ready, set, go.", "Next step."], words, samples) {
        check(cut[0].end > 1.65 && cut[0].end < 1.9,
              "the pause between the lines wins over a longer comma pause inside the earlier line, so \"go\" stays there (got \(cut[0].end))")
    }
    // CXVO3: this Mac heard "go" early (0.84–1.14 s, sounding 1.19–1.43) and "Next" from 1.20; the comma pause before "go" then
    // meets the gap between their times, and with "go" heard to 1.20 it ends right where "Next" starts. Neither is the line's pause.
    let early = audio(3, speech: [0.2...0.45, 0.55...0.8, 1.19...1.43, 1.68...1.9, 1.95...2.4])
    for goEnd in [1.14, 1.2] {
        let drift = heard([("Ready,", 0.2, 0.5), (" set,", 0.5, 0.84), (" go.", 0.84, goEnd), (" Next", 1.2, 1.92), (" step.", 1.92, 2.4)])
        if let cut = slices(["Ready, set, go.", "Next step."], drift, early) {
            check(cut[0].end > 1.43 && cut[0].end < 1.68, "\"go\" heard early to \(goEnd) s: the cut is between the lines, not in the comma pause (got \(cut[0].end))")
        }
    }
    // CXVO4: "set" heard ending at 0.76 while it sounds to 0.80, so its tail is inside "go"'s time; or a 30 ms breath in the comma
    // pause. Either gives that pause a sound before it; with this Mac's times the one ending nearest "Next" still wins.
    let tail = heard([("Ready,", 0.2, 0.5), (" set,", 0.5, 0.76), (" go.", 0.76, 1.14), (" Next", 1.2, 1.92), (" step.", 1.92, 2.4)])
    let breathing = audio(3, speech: [0.2...0.45, 0.55...0.8, 1.19...1.43, 1.68...1.9, 1.95...2.4], levels: [0.95...0.979: 0.01])
    let original = heard([("Ready,", 0.2, 0.5), (" set,", 0.5, 0.84), (" go.", 0.84, 1.14), (" Next", 1.2, 1.92), (" step.", 1.92, 2.4)])
    for (name, words, samples) in [("a tail of \"set\"", tail, early), ("a breath", original, breathing)] {
        if let cut = slices(["Ready, set, go.", "Next step."], words, samples) {
            check(cut[0].end > 1.43 && cut[0].end < 1.68, "\(name) before the comma pause: the cut is still between the lines (got \(cut[0].end))")
        }
    }
}

/// A one-word line with a long pause before it and a short one after: the second cut must not reuse the first pause.
private func oneWordLineChecks() {
    let samples = audio(3, speech: [0.1...0.9, 1.5...1.7, 1.85...2.8])
    let words = heard([("First", 0, 0.5), (" line.", 0.5, 0.86), (" Wow.", 0.92, 1.74), (" Last", 1.8, 2.4), (" line.", 2.4, 2.8)])
    guard let cut = slices(["First line.", "Wow.", "Last line."], words, samples) else { return }
    check(cut[0].end > 0.9 && cut[0].end < 1.5 && cut[1].end > 1.7 && cut[1].end < 1.85,
          "each cut of a one-word line lands in its own pause, the word in its own slice (got \(cut[0].end), \(cut[1].end))")
    checkEqual(cut.map(\.words), [[0, 1], [2], [3, 4]], "each line keeps its words")
}

/// Two lines read without a pause, the way a voice may run a line on into the next.
private func noPauseChecks() {
    let words = heard([("One", 0.2, 0.6), (" two", 0.6, 1.0), (" three", 1.0, 1.48), (" four", 1.48, 1.9), (" five", 1.9, 2.3), (" six", 2.3, 2.8)])
    let dip = audio(3, speech: [0.2...1.5, 1.54...2.8])
    if let cut = slices(["One two three", "four five six"], words, dip) {
        check(cut[0].end >= 1.5 && cut[0].end <= 1.54, "with only a short dip between the lines, the cut is in the dip (got \(cut[0].end))")
        checkEqual(cut[1].startsWithoutPause, true, "a seam without a pause is flagged so the user is told to listen")
    }
    let none = audio(3, speech: [0.2...2.8], levels: [1.7...1.709: 0.02])
    if let cut = slices(["One two three", "four five six"], words, none) {
        check(cut[0].end >= 1.7 && cut[0].end < 1.71,
              "with no quiet at all, the cut is at the quietest spot between the two words, not between their times (got \(cut[0].end))")
        checkEqual(cut[1].startsWithoutPause, true, "and that seam is flagged")
    }
    // A 40 ms run just under the gate and a 20 ms one of real silence: the quietest 10 ms is in the second (CXVO1).
    let two = audio(3, speech: [0.2...2.8], levels: [1.1...1.139: 0.0028, 1.6...1.619: 0])
    if let cut = slices(["One two three", "four five six"], words, two) {
        check(cut[0].end >= 1.6 && cut[0].end < 1.62, "without a pause, the cut takes the quietest 10 ms, not the longest run (got \(cut[0].end))")
    }
}

/// A batch of 90 ms (CXVO1: it used to throw forever) and word times that overlap across the boundary (they used to throw).
private func shortAndOverlappingChecks() {
    let short = audio(0.09, speech: [0.005...0.035, 0.055...0.085])
    if let cut = slices(["A", "B"], heard([("A", 0.005, 0.035), (" B", 0.055, 0.085)]), short) {
        check(cut[0].end >= 0.035 && cut[0].end <= 0.055, "a 90 ms batch of two lines still splits between them (got \(cut[0].end))")
    }
    let samples = audio(3.5, speech: [0.2...1.45, 1.8...3.2])
    let overlap = heard([("An", 0.2, 0.4), (" average", 0.4, 0.9), (" days.", 0.9, 1.95), (" All", 1.65, 2.1), (" survived.", 2.1, 3.2)])
    if let cut = slices(["An average days.", "All survived."], overlap, samples) {
        check(cut[0].end > 1.45 && cut[0].end < 1.8, "word times that overlap in order are searched, not refused (got \(cut[0].end))")
    }
}

/// Which line a word belongs to, by its letters (CXVO1).
private func wordOwnerChecks() {
    // Eleven's character times can give "\nGo"; the words then spell the script exactly and come back as they are.
    let samples = audio(3, speech: [0.1...0.9, 1.2...2.8])
    let newline = heard([("All", 0.1, 0.4), (" done.", 0.4, 0.9), ("\nGo", 0.9, 1.4), (" to", 1.4, 1.6), (" the", 1.6, 1.8), (" station.", 1.8, 2.8)])
    if let cut = slices(["All done.", "Go to the station."], newline, samples) {
        checkEqual(cut[1].words, [2, 3, 4, 5], "a word heard as \"\\nGo\" belongs to the line its letters are in")
    }
    // A lone "!" sharing its times with the next word: the word, not the "!", goes with the line.
    let bang = heard([("Ready", 0.1, 0.9), ("!", 0.9, 1.4), (" Go", 0.9, 1.4), (" to", 1.4, 1.6), (" the", 1.6, 1.8), (" station.", 1.8, 2.8)])
    if let cut = slices(["Ready!", "Go to the station."], bang, samples) {
        checkEqual(cut[1].words, [2, 3, 4, 5], "a word that shares its times with a lone \"!\" is still found as itself")
    }
}

/// Slices saved in recovery records before 2026-12-10 have neither field: they decode, and their words are found by time.
private func savedSliceChecks() {
    let json = Data(#"{"part": {"line": 0, "text": "Hello world."}, "start": 0.5, "end": 2}"#.utf8)
    guard let slice = try? JSONDecoder().decode(SkyStudioVoiceSplit.Slice.self, from: json) else {
        return check(false, "a slice saved before 2026-12-10 still decodes")
    }
    check(slice.words == nil && slice.startsWithoutPause == nil, "an old slice has no word list and no seam flag")
    let words = heard([("Hi", 0, 0.4), (" Hello", 0.6, 1), (" world.", 1, 1.8), (" Next", 2.1, 2.5)])
    checkEqual(SkyStudioVoiceSplit.words(of: slice, in: words).map(\.text), [" Hello", " world."], "an old slice finds its words by time, as before")
}

/// unclear_seam_line_indices: only seams between two lines; the listening step stays in get_job once the lines are in (CXVO1).
private func reportChecks() {
    do {
        let lines = ["Hello world.", "Good night.", "See you."]
        let catalog = SkyStudioCatalog(models: [SkyStudioModel(id: "index-tts-2", kind: "voice_clone", title: "Clone",
                                                               limits: ["max_characters_by_language": ["other": 300]])])
        let reading = SkyStudioVoiceReading(model: "auto", packs: true, timing: .aligned, transcribes: true, switchedForTiming: false)
        let draft = try SkyStudioVoicePlan.draft(lines: lines, kind: "voice_clone", voice: sampleVoiceID, reading: reading, language: "en", catalog: catalog)
        let quoted: JSONValue = ["credits": 2.5, "voice_plan": ["selection": ["model": "index-tts-2"], "rule": "en_80"],
                                 "batches": .array(draft.speech.map { _ in ["credits": 2.5] }), "one_time": []]
        guard let quote = SkyStudioQuote(json: quoted) else { return check(false, "a quote reads") }
        let input = SkyStudioVoiceCheckpoint.Input(lines: lines.map { .init(text: $0) }, language: "en", voice: sampleVoiceID, speed: 1,
            subtitles: true, folder: URL(fileURLWithPath: "/tmp/seam-checks"), playhead: 0)
        var checkpoint = SkyStudioVoiceCheckpoint(input: input, projectPath: nil, projectToken: "run-p1", plan: try SkyStudioVoicePlan.quoted(draft, quote: quote))
        guard checkpoint.batches.count == 1 else { return check(false, "three short lines share one batch") }
        let part = { (line: Int) in SkyStudioVoiceBatch.Part(line: line, text: lines[line]) }
        checkpoint.batches[0].analysis = .init(words: [], slices: [.init(part: part(0), start: 0, end: 1), .init(part: part(1), start: 1, end: 2, startsWithoutPause: true),
                                                                  .init(part: part(2), start: 2, end: 3)], timing: .aligned)
        checkEqual(checkpoint.unclearSeamLines, [0, 1], "a seam without a pause names both its lines")
        checkEqual(checkpoint.detail(recoveryFile: "/r.json")["unclear_seam_line_indices"], [0, 1], "get_job lists them")
        checkpoint.applied = ["added": []]
        check(checkpoint.detail(recoveryFile: "/r.json")["next_step"]?.stringValue?.contains("unclear_seam_line_indices") == true,
              "once the lines are in, get_job still asks the AI to have the user listen there")
        checkpoint.batches[0].analysis = .init(words: [], slices: [.init(part: part(0), start: 0, end: 1), .init(part: part(0), start: 1, end: 2, startsWithoutPause: true),
                                                                  .init(part: part(1), start: 2, end: 3)], timing: .aligned)
        check(checkpoint.unclearSeamLines == nil, "two pieces of one line are joined back sample for sample: no seam to report")
    } catch { check(false, "seam report checks: \(error)") }
}

/// The cases of the second review round (CXVO2).
private func secondRoundChecks() {
    // A model's exact character times: "走。" | "等，先别动。", the comma's pause folded into "等，" and longer than the pause between.
    let exact = audio(3, speech: [0.3...0.94, 1.119...1.33, 1.73...2.5])
    let zh = heard([("走。", 0.3, 0.94), ("等，", 1.119, 1.73), ("先", 1.73, 1.95), ("别", 1.95, 2.15), ("动。", 2.15, 2.5)])
    if let cut = slices(["走。", "等，先别动。"], zh, exact, exact: true) {
        check(cut[0].end > 0.94 && cut[0].end < 1.119, "the pause spanning the gap between exact word times wins over the comma's (got \(cut[0].end))")
    }
    // The same with a breath before "等": the pause ends 69 ms before the word, yet it spans the gap between the exact times.
    let breath = audio(3, speech: [0.3...0.94, 1.119...1.33, 1.73...2.5], levels: [1.05...1.118: 0.01])
    if let cut = slices(["走。", "等，先别动。"], zh, breath, exact: true) {
        check(cut[0].end > 0.94 && cut[0].end < 1.05, "a pause spanning the words' gap wins even with a breath after it (got \(cut[0].end))")
    }
    // "。" timed across the pause, so both words meet where "等" starts: the pause ends a window before it, which counts as at it.
    let period = heard([("走。", 0.3, 1.119), ("等，", 1.119, 1.73), ("先", 1.73, 1.95), ("别", 1.95, 2.15), ("动。", 2.15, 2.5)])
    if let cut = slices(["走。", "等，先别动。"], period, exact, exact: true) {
        check(cut[0].end > 0.94 && cut[0].end < 1.119, "a pause ending within 50 ms of the later line's first word ends at it (got \(cut[0].end))")
    }
    // A one-word first line heard from the batch's start: the silence before any sound is never the pause between the lines.
    let lead = audio(2, speech: [0.3...0.6, 1.0...1.9])
    if let cut = slices(["Hi.", "Next one."], heard([("Hi.", 0, 0.3), (" Next", 0.25, 1.05), (" one.", 1.05, 1.9)]), lead) {
        check(cut[0].end > 0.6 && cut[0].end < 1.0, "the silence before the first sound is not a pause between two lines (got \(cut[0].end))")
    }
    // "Wow." heard 0.92–1.36, inside the pause before it (0.9–1.5); "Last" heard early: the middle slice keeps its sound.
    let wow = audio(3, speech: [0.1...0.9, 1.5...1.78, 1.92...2.8])
    let early = heard([("First", 0, 0.5), (" line.", 0.5, 0.86), (" Wow.", 0.92, 1.36), (" Last", 1.48, 1.85), (" line.", 1.85, 2.8)])
    if let cut = slices(["First line.", "Wow.", "Last line."], early, wow) {
        let loud = wow[Int(cut[1].start * 1000)..<Int(cut[1].end * 1000)].contains { abs($0) > 0.05 }
        check(loud && cut[1].end > 1.78 && cut[1].end < 1.92,
              "a pause cut short by the search window is measured whole: the one-word line keeps its sound (got \(cut[1].start)–\(cut[1].end))")
    }
    // The script says "Café" (one é), the words "Cafe\u{301}" (e and an accent): equal Strings, different UTF-16. No crash.
    let cafe = audio(1.6, speech: [0.1...0.6, 0.95...1.4])
    if let cut = slices(["Café.", "Va."], heard([("Cafe\u{301}.", 0.1, 0.6), ("\nVa.", 0.9, 1.4)]), cafe) {
        checkEqual(cut[1].words, [1], "canonically equal text: each word still finds its line")
        check(cut[0].end > 0.6 && cut[0].end < 0.95, "and the cut is in the pause (got \(cut[0].end))")
    }
    // 90 ms, words at 1–9 ms and 13–21 ms: too little audio to measure, so the cut goes where the words' times meet.
    let tiny = audio(0.09, speech: [0.001...0.009, 0.013...0.021])
    if let cut = slices(["A", "B"], heard([("A", 0.001, 0.009), (" B", 0.013, 0.021)]), tiny) {
        check(cut[0].end >= 0.009 && cut[0].end <= 0.013, "a batch with words 4 ms apart still splits between them (got \(cut[0].end))")
        checkEqual(cut[1].startsWithoutPause, true, "and says the seam was not measured")
    }
    // A lone "!" heard after "Ready" (the words spell the script exactly): the line's last word for the search is "Ready" (CXVO4).
    let bang = heard([("Ready", 0.2, 0.8), ("!", 0.82, 1.1), ("\nGo,", 1.1, 1.7), (" now", 1.7, 1.9), (" we", 1.9, 2.1), (" go.", 2.1, 2.6)])
    if let cut = slices(["Ready!", "Go, now we go."], bang, audio(3, speech: [0.2...0.8, 1.2...1.45, 1.7...2.6])) {
        check(cut[0].end > 0.8 && cut[0].end < 1.2, "a lone \"!\" is not the line's last word: the cut is before \"Go,\" (got \(cut[0].end))")
    }
    // A stray "zzz" heard at exactly "Go"'s times: the word that spells "Go" is the one kept.
    let stray = heard([("Ready", 0.1, 0.9), ("zzz", 0.9, 1.4), (" Go", 0.9, 1.4), (" to", 1.4, 1.6), (" the", 1.6, 1.8), (" station.", 1.8, 2.8)])
    if let cut = slices(["Ready.", "Go to the station."], stray, audio(3, speech: [0.1...0.9, 1.2...2.8])) {
        checkEqual(cut[1].words, [2, 3, 4, 5], "a stray word sharing a word's times never takes its place")
    }
    // No pause, a 30 ms dip, and 5 ms of silence in the last, short window before the end of the batch: the dip wins.
    let tail = audio(2.005, speech: [0.2...1.949], levels: [1.5...1.529: 0.002])
    let ends = heard([("One", 0.2, 0.6), (" two", 0.6, 1.0), (" three", 1.0, 1.48), (" four", 1.48, 2.0), (" five", 2.0, 2.005)])
    if let cut = slices(["One two three", "four five"], ends, tail) {
        check(cut[0].end >= 1.5 && cut[0].end < 1.53, "without a pause, a short last window never wins over the full ones (got \(cut[0].end))")
    }
}
