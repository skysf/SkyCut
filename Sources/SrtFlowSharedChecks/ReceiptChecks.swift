import Foundation
import SrtFlowShared

// The receipt (docs/plans/2026-12-17-edit-receipt.md sections 3, 4.7): what it may claim (a no-op split is no change; a cut
// is clean only on a measured pause; unverified parts are named in the summary), spots with the overflow count, subtitles
// that no longer match, added material at another frame rate, and its JSON (snake_case, seconds to the millisecond).

/// The take of WordChecks: ten words one a second, covered 0…60 s.
private let take = WordRevision(revision: "rev-7", assets: ["T": AssetWords(
    covered: [SourceSpan(start: 0, end: 60)],
    words: (0..<60).map { IndexWord(text: "w\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
)])

private let sentences = Fixture.snapshot([Fixture.sound([
    Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
    Fixture.piece("c", "T", 6, 10, source: 6, settings: "c")
])])

/// The receipt with every cut side judged `verdict`.
private func receipt(_ before: EditSnapshot, _ after: EditSnapshot, verdict: CutVerdict.Kind? = .inPause,
                     words: WordRevision = take) -> EditReceipt {
    let diff = Fixture.diff(before, after)
    let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
        var judged = cut
        judged.outgoing?.verdict = verdict.map { CutVerdict(kind: $0) }
        judged.incoming?.verdict = verdict.map { CutVerdict(kind: $0) }
        return judged
    }
    return EditReceipt.make(diff: diff, cuts: cuts, words: words)
}

func runReceiptChecks() {
    checkClaims()
    checkCleanOnlyOnPause()
    checkStaleSubtitleOverMusic()
    checkSpots()
    checkSubtitlesAndFrameRates()
    checkJSON()
}

/// The receipt's JSON never says clean without a measured pause on every side (Codex CXRCPT1 finding 11, sweep (b)): every
/// pair of verdicts, including none, through the JSON as the AI reads it.
private func checkCleanOnlyOnPause() {
    let kinds: [CutVerdict.Kind?] = [nil, .inPause, .quietSpot, .onSpeech, .onSound, .fileEdge, .unverified]
    let deleted = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                   Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")])])
    let diff = Fixture.diff(sentences, deleted)
    var wrong: [String] = []
    for outgoing in kinds {
        for incoming in kinds {
            let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
                var judged = cut
                judged.outgoing?.verdict = outgoing.map { CutVerdict(kind: $0) }
                judged.incoming?.verdict = incoming.map { CutVerdict(kind: $0) }
                return judged
            }
            guard let data = try? EditReceipt.make(diff: diff, cuts: cuts, words: take).json(),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let listed = object["cuts"] as? [[String: Any]] else {
                wrong.append("unreadable JSON")
                continue
            }
            for cut in listed where cut["clean"] as? Bool == true {
                let sides = ["outgoing", "incoming"].compactMap { cut[$0] as? [String: Any] }
                let verdicts = sides.map { ($0["verdict"] as? [String: Any])?["kind"] as? String }
                if sides.isEmpty || verdicts.contains(where: { $0 != "in_pause" }) { wrong.append("\(verdicts)") }
            }
        }
    }
    check(wrong.isEmpty, "the JSON says clean only where every side is a measured pause: \(wrong)")
}

private func checkClaims() {
    var split = sentences
    split.tracks[0].pieces[2].end = 8
    split.tracks[0].pieces.append(Fixture.piece("d", "T", 8, 10, source: 8, settings: "c"))
    let noop = receipt(sentences, split)
    check(noop.isEmpty, "a split that changes nothing gives an empty receipt")
    check(noop.summary.hasPrefix("No changes."), "and says so: \(noop.summary)")
    checkEqual(noop.unchanged.runs, 3, "with every run unchanged")

    let deleted = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                   Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")])])
    let clean = receipt(sentences, deleted)
    checkEqual(clean.words.lost.map(\.text), ["w3 w4 w5"], "a deleted sentence's words are lost")
    checkEqual(clean.cuts.map(\.clean), [true], "its one cut, judged in a pause on both sides, is clean")
    check(clean.summary.contains("3 word(s) lost in 1 passage(s)") && !clean.summary.contains("Unverified"),
          "the summary names the loss and no unverified part: \(clean.summary)")
    checkEqual(clean.wordsRevision, "rev-7", "the receipt says which word revision it read")
    checkEqual(clean.unchanged.runs, 2, "the two other sentences are unchanged")
    checkEqual(clean.unchanged.moved, 1, "one of them moved earlier")

    let unmeasured = receipt(sentences, deleted, verdict: nil)
    checkEqual(unmeasured.cuts.map(\.clean), [false], "a cut nobody measured is never clean")
    check(unmeasured.couldNotCheck.contains { $0.contains("not measured") } && unmeasured.summary.contains("Unverified"),
          "and the summary says something is unverified: \(unmeasured.summary)")

    let inWord = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                  Fixture.piece("c", "T", 3, 6.5, source: 6.5, settings: "c")])])
    let clipped = receipt(sentences, inWord, verdict: .onSpeech)
    check(clipped.words.clipped.contains { $0.state == .clipped && $0.word == "w6" }, "a cut inside “w6” judged on speech clips it")
    check(clipped.summary.contains("clipped"), "the summary says so: \(clipped.summary)")

    let blind = receipt(sentences, deleted, words: .empty)
    check(blind.words.lost.isEmpty && !blind.words.unknown.isEmpty, "without words, nothing is claimed lost; the stretch is unknown")
    check(blind.summary.contains("Unverified"), "and the summary names it: \(blind.summary)")
}

/// The WhyWithSky step-0 miss (acceptance 12.5, miss 1): a narration sentence deleted, its subtitle line left over music and
/// an effect that have no word data. Music and effects carry no words, so the line is checked, and it no longer matches.
/// A sound nobody named might be speech: then the line is unchecked, and named.
private func checkStaleSubtitleOverMusic() {
    func scene(narration: Bool, bed: String?) -> EditSnapshot {
        var tracks = [Fixture.sound(narration ? [Fixture.piece("n", "T", 146.761, 148.735, source: 3.2, audioOnly: true, role: "voice")] : [],
                                    lane: "a1", name: "A1"),
                      Fixture.sound([Fixture.piece("m", "MUSIC", 0, 300, source: 0, audioOnly: true, role: bed)], lane: "a3", name: "A3"),
                      Fixture.sound([Fixture.piece("e", "SFX", 148.135, 148.6, source: 0, audioOnly: true, role: "effects")],
                                    lane: "a5", name: "A5")]
        tracks.insert(Fixture.picture([Fixture.piece("v", "V", 0, 300, source: 0)]), at: 0)
        return Fixture.snapshot(tracks, subtitles: [SnapshotCue(id: "line", start: 146.749, end: 148.704, text: "w3 w4")])
    }
    let stale = receipt(scene(narration: true, bed: "music"), scene(narration: false, bed: "music"))
    checkEqual(stale.subtitles.map(\.cue), ["line"], "a line left over music and an effect without words is checked, and no longer matches")
    checkEqual(stale.subtitles.first?.heard, "", "nothing is said there now")
    let unknownBed = receipt(scene(narration: true, bed: "other"), scene(narration: false, bed: "other"))
    check(unknownBed.subtitles.isEmpty, "over a sound nobody named (it may be speech) the line can't be checked")
    check(unknownBed.couldNotCheck.contains { $0.hasPrefix("subtitles: 1 line(s) not checked") && $0.contains("(line)") },
          "and the receipt names it: \(unknownBed.couldNotCheck)")
}

private func checkSpots() {
    // Thirty short clips; every other one deleted with a ripple: fifteen new cuts, each a spot of its own once padded.
    let clips = (0..<30).map { Fixture.piece("c\($0)", "T", Double($0) * 4, Double($0) * 4 + 4, source: Double($0) * 2, settings: "\($0)") }
    let kept = clips.enumerated().filter { $0.offset % 2 == 0 }.enumerated().map { position, element -> SnapshotPiece in
        var piece = element.element
        piece.start = Double(position) * 4
        piece.end = piece.start + 4
        return piece
    }
    let many = receipt(Fixture.snapshot([Fixture.sound(clips)]), Fixture.snapshot([Fixture.sound(kept)]), verdict: .onSpeech)
    checkEqual(many.spots.count, 12, "at most 12 spots are listed")
    check(many.moreSpots > 0, "and the rest are counted (\(many.moreSpots))")
    check(zip(many.spots, many.spots.dropFirst()).allSatisfy { $0.0.to < $0.1.from }, "spots are in order and apart (merged where they touch)")
    check(many.spots.allSatisfy { $0.from >= 0 && $0.to <= 60 + 1e-9 }, "spots stay inside the film")
}

private func checkSubtitlesAndFrameRates() {
    var before = sentences
    before.subtitles = [SnapshotCue(id: "q1", start: 6, end: 8, text: "w6 w7"), SnapshotCue(id: "q2", start: 0, end: 2, text: "w0 w1")]
    var after = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                 Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")])])
    // q1 stayed at 6–8 s while its sentence moved to 3–7 s: under it now "w9", not its "w6 w7". q2's words did not change.
    after.subtitles = [SnapshotCue(id: "q1", start: 6, end: 8, text: "w6 w7"), SnapshotCue(id: "q2", start: 0, end: 2, text: "w0 w1")]
    let mismatch = receipt(before, after)
    checkEqual(mismatch.subtitles.map(\.cue), ["q1"], "a cue left behind over other words no longer matches")
    checkEqual(mismatch.subtitles.first?.heard, "w9", "it gives the words heard there now")
    after.subtitles[0] = SnapshotCue(id: "q1", start: 3, end: 5, text: "w6 w7")
    check(receipt(before, after).subtitles.isEmpty, "a cue that moved with its words still matches")

    let picture = Fixture.snapshot([Fixture.picture([Fixture.piece("v", "V", 0, 10, source: 0, frameRate: 30)])], frameRate: 30)
    var added = picture
    added.tracks[0].pieces.append(Fixture.piece("n", "N", 10, 15, source: 0, frameRate: 25))
    added.tracks[0].pieces.append(Fixture.piece("m", "M", 15, 20, source: 0, frameRate: 60))
    added.tracks[0].pieces[0].end = 9
    added.output.length = 20
    let rates = receipt(picture, added)
    checkEqual(rates.frameRate.map(\.clip), ["n"], "25 fps material added to a 30 fps project doesn't fit; 60 does; an old clip trimmed is not new")
}

private func checkJSON() {
    let deleted = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                   Fixture.piece("c", "T", 3, 7.0004, source: 6, settings: "c")])])
    guard let data = try? receipt(sentences, deleted).json(), let text = String(data: data, encoding: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        check(false, "the receipt encodes as a JSON object")
        return
    }
    for key in ["summary", "words_revision", "output", "words", "cuts", "sync", "replaced_sound", "subtitles", "frame_rate",
                "changes", "unchanged", "spots", "more_spots", "could_not_check"] {
        check(object[key] != nil, "the JSON has \(key)")
    }
    check(text.contains("\"source_time\"") && text.contains("\"clickHint\"") == false, "keys are snake_case")
    check(!text.contains("7.0004"), "seconds are rounded to the millisecond")
}
