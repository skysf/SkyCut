import Foundation
import SrtFlowShared

// The receipt's reasons as kinds and the person's counts (edit receipt plan section 9): every spot reason and held fix carries
// a kind beside its English text, the text is the one the AI always read, and neither kind is in the JSON; the counts are
// defined once (changed, needs a look, unverified) and the summary line counts with them.

func runKindChecks() {
    checkSpotTexts()
    checkHeldTexts()
    checkKindsStayOutOfJSON()
    checkCounts()
}

/// The take of the receipt checks: a word a second, covered 0…60 s.
private let take = WordRevision(revision: "kinds", assets: ["T": AssetWords(
    covered: [SourceSpan(start: 0, end: 60)],
    words: (0..<60).map { IndexWord(text: "w\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
)])

private let sentences = Fixture.snapshot([Fixture.sound([
    Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
    Fixture.piece("c", "T", 6, 10, source: 6, settings: "c")
])])

private func judged(_ before: EditSnapshot, _ after: EditSnapshot, _ verdict: CutVerdict.Kind?, level: Double? = nil) -> EditReceipt {
    let diff = Fixture.diff(before, after)
    let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
        var judged = cut
        judged.outgoing?.verdict = verdict.map { CutVerdict(kind: $0) }
        judged.incoming?.verdict = verdict.map { CutVerdict(kind: $0) }
        judged.outgoing?.levelDB = level
        judged.incoming?.levelDB = level
        return judged
    }
    return EditReceipt.make(diff: diff, cuts: cuts, words: take)
}

/// The English the AI read before the kinds existed, word for word.
private func checkSpotTexts() {
    checkEqual(SpotReason.edited(track: "V1", sound: false).text, "V1 picture edited", "an edited picture")
    checkEqual(SpotReason.edited(track: "A1", sound: true).text, "A1 sound edited", "an edited sound")
    checkEqual(SpotReason.moved(track: "A2", sound: true, shift: 0.2).text, "A2 sound moved +0.200 s", "a move")
    checkEqual(SpotReason.cut(track: "V1", verdicts: [.inPause, .onSpeech]).text, "V1: cut in_pause, on_speech", "a cut")
    checkEqual(SpotReason.clickHint(track: "A1").text, "A1: click hint at a hard cut", "a click hint")
    checkEqual(SpotReason.clippedWord("w6", maybe: false).text, "clipped word “w6”", "a clipped word")
    checkEqual(SpotReason.clippedWord("w6", maybe: true).text, "maybe clipped word “w6”", "a maybe clipped word")
    checkEqual(SpotReason.sync(.drift).text, "picture and sound out of step", "drift")
    checkEqual(SpotReason.sync(.unlinked).text, "picture and sound no longer linked", "unlinked")
    checkEqual(SpotReason.sync(.unverified).text, "picture and sound unverified", "a pair not told apart")
    checkEqual(SpotReason.replacedSound(.needsLook).text, "replaced sound: check the lips", "replaced sound")
    checkEqual(SpotReason.replacedSound(.unverified).text, "replaced sound: check the lips", "replaced sound, either status")
    checkEqual(SpotReason.subtitle.text, "subtitle doesn't match the words heard", "a subtitle")
    checkEqual(SpotReason.frameRate(25, project: 30).text, "frame rate 25.0 in a 30.0 fps project", "a frame rate")
    checkEqual(SpotReason.item("text", .added).text, "text added", "an item")
    // A code shot's kinds (code-shots plan section 9): the text each gives the AI once the receipt finds them.
    checkEqual(SpotReason.moment("shatter", .moved).text, "moment “shatter” moved", "a moved moment")
    checkEqual(SpotReason.moment("shatter", .new).text, "new moment “shatter”", "a new moment")
    checkEqual(SpotReason.moment("shatter", .gone).text, "moment “shatter” gone", "a moment gone")
    checkEqual(SpotReason.moment("shatter", .hidden).text, "moment “shatter” no longer shown", "a moment trimmed out")
    checkEqual(SpotReason.drawnAgain(track: "V2").text, "V2 code shot drawn again", "a shot drawn again")
    checkEqual(SpotReason.tie("land", .made).text, "tied to moment “land”", "a tie made")
    checkEqual(SpotReason.tie("land", .removed).text, "no longer tied to moment “land”", "a tie removed")
    checkEqual(SpotReason.tie("land", .changed).text, "tie to moment “land” changed", "a tie changed")
    checkEqual(SpotReason.offMoment("shatter", why: .linkageOff).text,
               "tied item off moment “shatter”: the Linkage switch was off", "a tied item off its moment")
    checkEqual(SpotReason.offMoment("shatter", why: .otherSystem).text,
               "tied item off moment “shatter”: its shot was recovered in another rendering environment", "off its moment after a recovery")
    checkEqual(SpotReason.nearMoment("land").text, "was on moment “land”, now off it", "an item no longer on a moment")
    checkEqual(SpotReason.steppedDown(track: "V2").text, "V2 code shot drawn with a simpler method", "a simpler drawing")

    // A cut inside "w6" judged on speech: the spots carry a kind for each reason, in the same order.
    let inWord = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                  Fixture.piece("c", "T", 3, 6.5, source: 6.5, settings: "c")])])
    let clipped = judged(sentences, inWord, .onSpeech)
    check(!clipped.spots.isEmpty && clipped.spots.allSatisfy { $0.reasons == $0.kinds.map(\.text) },
          "each spot's reasons are its kinds' texts: \(clipped.spots.map(\.reasons))")
    check(clipped.spots.flatMap(\.kinds).contains(.clippedWord("w6", maybe: false))
          && clipped.spots.flatMap(\.kinds).contains(.cut(track: "V1", verdicts: [.onSpeech])),
          "the clipped word and the cut on speech are there as kinds: \(clipped.spots.map(\.kinds))")
}

private func checkHeldTexts() {
    checkEqual(HeldFix.Reason.wouldChangeWords("w1 w2").text, "it would change the words heard (w1 w2)", "words named")
    checkEqual(HeldFix.Reason.wouldChangeWords(nil).text, "it would change the words heard", "the dry run's words")
    checkEqual(HeldFix.Reason.pauseTooFar(0.3).text, "the nearest pause is more than 0.3 s away", "the judge's reach")
    checkEqual(HeldFix.Reason.wholeFilm("A1 fader").text, "it would change the whole film (A1 fader)", "the whole film")
    checkEqual(HeldFix.Reason.beyondSpan("T.mov 1.300–2.000 s").text, "it would change more than its own span (T.mov 1.300–2.000 s)",
               "beyond its span")
    checkEqual(HeldFix.Reason.cantApply("its clip is too short for a fade").text,
               "SkyCut can't apply it: its clip is too short for a fade", "the App's dry run")
    let held = HeldFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 1, clip: "a", reason: .handsOff)
    checkEqual(held.why, "it touches what the person changed by hand", "a held fix's why is its reason's text")
}

/// The kinds are for the App: the AI's JSON has exactly the keys it had.
private func checkKindsStayOutOfJSON() {
    let inWord = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                  Fixture.piece("c", "T", 3, 6.5, source: 6.5, settings: "c")])])
    var receipt = judged(sentences, inWord, .onSpeech)
    receipt.setFixes(ReceiptFixes(revision: "p1-r1", ready: [], held: [
        HeldFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 3, clip: "a", reason: .wouldStillCut("w6"))
    ]))
    guard let data = try? receipt.json(), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let spots = object["spots"] as? [[String: Any]], let held = (object["fixes"] as? [String: Any])?["held"] as? [[String: Any]] else {
        check(false, "the receipt with a held fix encodes as JSON")
        return
    }
    check(!spots.isEmpty && spots.allSatisfy { Set($0.keys) == ["from", "to", "reasons"] }, "a spot's JSON keys: \(spots.map(\.keys))")
    checkEqual(held.map { Set($0.keys) }, [["id", "kind", "track", "at", "clip", "why"]], "a held fix's JSON keys")
    checkEqual(held.first?["why"] as? String, "its new place would still cut “w6”", "and its why")
}

private func checkCounts() {
    // A cut inside "w6", judged on speech: one cut that clips one word is one thing to look at, not two.
    let inWord = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                  Fixture.piece("c", "T", 3, 6.5, source: 6.5, settings: "c")])])
    let clipped = judged(sentences, inWord, .onSpeech)
    checkEqual(clipped.counts.needsLook, 1, "a cut on speech that clips a word counts once (\(clipped.words.clipped.count) clipped)")
    checkEqual(clipped.counts.changed, clipped.output.count + clipped.changes.count + clipped.moves.count + clipped.gaps.count
               + clipped.items.count, "changed counts every change the receipt lists")
    check(clipped.summary.hasPrefix("\(clipped.counts.changed) change(s)"), "the summary counts with it: \(clipped.summary)")

    // The same cut in a measured pause: nothing to look at; unmeasured: nothing to look at, one part unverified.
    let deleted = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0),
                                                   Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")])])
    checkEqual(judged(sentences, deleted, .inPause).counts.needsLook, 0, "a clean cut needs no look")
    let unmeasured = judged(sentences, deleted, nil)
    checkEqual(unmeasured.counts.needsLook, 0, "a cut not measured is not a finding")
    checkEqual(unmeasured.counts.unverified, unmeasured.couldNotCheck.count, "unverified is what could_not_check names")
    check(unmeasured.counts.unverified > 0 && unmeasured.summary.contains("Unverified: \(unmeasured.counts.unverified) part(s)"),
          "and the summary says the same number: \(unmeasured.summary)")
    // Loud at a hard cut in a pause: a click hint is a finding.
    checkEqual(judged(sentences, deleted, .inPause, level: -6).counts.needsLook, 1, "a click hint needs a look")

    // Only the canvas changed: one change, which the summary counts too (it used to say "Changes: output…").
    let canvas = judged(sentences, Fixture.snapshot(sentences.tracks, canvas: "9:16"), .inPause)
    checkEqual(canvas.counts, ReceiptCounts(changed: 1, needsLook: 0, unverified: 0), "a new canvas is one change")
    check(canvas.summary.hasPrefix("1 change(s): output"), "the summary counts the whole film's change: \(canvas.summary)")
}
