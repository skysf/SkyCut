import Foundation
import SrtFlowShared

// Cuts (docs/plans/2026-12-17-edit-receipt.md 4.5): only the edges a round created or moved; a ripple delete makes one cut
// between the runs around it, a delete that leaves a gap two; the film's new start and end; each track's own seam rule (the
// engine leaves exactly 10 ms as a gap); unheard runs are no edge; the click rule on hard edges; the words a cut splits with
// the verdict on the original position.

func runCutChecks() {
    checkExposedEdges()
    checkSeamRules()
    checkClicksAndClippedWords()
    checkRepeatsJoinsAndCoverage()
}

private func voice(_ pieces: [SnapshotPiece]) -> EditSnapshot { Fixture.snapshot([Fixture.sound(pieces)]) }

private let threeSentences = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("b", "T", 5, 10, source: 20),
                                    Fixture.piece("c", "T", 10, 15, source: 40)])

private func checkExposedEdges() {
    check(EditCuts.exposed(Fixture.diff(threeSentences, threeSentences)).isEmpty, "no edit, no cut")

    let ripple = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("c", "T", 5, 10, source: 40)])
    let cuts = EditCuts.exposed(Fixture.diff(threeSentences, ripple))
    checkEqual(cuts.map(\.place), [.between], "a ripple delete makes one cut, between the runs around it (not the film's end again)")
    checkEqual(cuts.first?.outgoing?.clip, "a", "its outgoing side is the run before")
    checkClose(cuts.first?.outgoing?.sourceTime, 5, "at that run's own source end")
    checkEqual(cuts.first?.incoming?.clip, "c", "its incoming side is the run after")
    checkClose(cuts.first?.incoming?.sourceTime, 40, "at that run's own source start")

    let gap = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("c", "T", 10, 15, source: 40)])
    checkEqual(EditCuts.exposed(Fixture.diff(threeSentences, gap)).map(\.place), [.gap, .gap],
               "a delete that leaves a gap makes two cuts: a tail and a head next to the gap")

    let firstGone = voice([Fixture.piece("b", "T", 0, 5, source: 20), Fixture.piece("c", "T", 5, 10, source: 40)])
    checkEqual(EditCuts.exposed(Fixture.diff(threeSentences, firstGone)).map(\.place), [.filmStart],
               "deleting the first sentence makes the film's start a new cut")

    let trimmedEnd = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("b", "T", 5, 10, source: 20),
                            Fixture.piece("c", "T", 10, 14, source: 40)])
    checkEqual(EditCuts.exposed(Fixture.diff(threeSentences, trimmedEnd)).map(\.place), [.filmEnd], "trimming the last sentence's end moves the film's end")

    let widened = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("b", "T", 5, 10, source: 20),
                         Fixture.piece("c", "T", 12, 17, source: 40)])
    let wider = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("b", "T", 5, 10, source: 20),
                       Fixture.piece("c", "T", 14, 19, source: 40)])
    check(EditCuts.exposed(Fixture.diff(widened, wider)).isEmpty, "a gap that only grew keeps its two edges: no new cut")

    var muted = threeSentences
    muted.tracks[0].pieces[1].level = 0
    checkEqual(EditCuts.exposed(Fixture.diff(threeSentences, muted)).map(\.place), [.gap, .gap],
               "a muted run is no edge: the runs around it now end and start at silence")
}

private func checkSeamRules() {
    // A tolerance a binary fraction can hold exactly (0.25 s), so "exactly the tolerance" is exact: the rules differ only there.
    func seamed(_ snapshot: EditSnapshot, inclusive: Bool) -> EditSnapshot {
        var copy = snapshot
        copy.tracks[0].seam = SeamRule(tolerance: 0.25, inclusive: inclusive)
        return copy
    }
    let tight = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("c", "T", 5.25, 10.25, source: 40)])
    checkEqual(EditCuts.exposed(Fixture.diff(seamed(threeSentences, inclusive: false), seamed(tight, inclusive: false))).map(\.place),
               [.gap, .gap], "the engine's rule (<) leaves a gap of exactly the tolerance: two cuts")
    checkEqual(EditCuts.exposed(Fixture.diff(seamed(threeSentences, inclusive: true), seamed(tight, inclusive: true))).map(\.place),
               [.between], "the export's rule (>) plays it as one seam")
}

private func checkClicksAndClippedWords() {
    let ripple = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("c", "T", 5, 10, source: 40)])
    var cut = EditCuts.exposed(Fixture.diff(threeSentences, ripple))[0]
    let tolerances = Fixture.tolerances
    check(EditCuts.clickHint(cut, tolerances: tolerances) == nil, "no levels read: no hint either way")
    cut.outgoing?.levelDB = -60
    cut.incoming?.levelDB = -30
    checkEqual(EditCuts.clickHint(cut, tolerances: tolerances)?.levelsDB, [-60, -30], "a hard cut with one side above -45 dBFS is a click hint, with its levels")
    cut.incoming?.levelDB = -50
    check(EditCuts.clickHint(cut, tolerances: tolerances) == nil, "both sides below the line: no hint")
    cut.incoming?.levelDB = -30
    cut.incoming?.edge = SnapshotEdge(fade: 0.01)
    check(EditCuts.clickHint(cut, tolerances: tolerances) == nil, "a faded edge is no click hint")

    // A word 39.8…40.4 s of the take: the incoming side at 40 s splits it.
    let words = WordRevision(revision: "r", assets: ["T": AssetWords(covered: [SourceSpan(start: 0, end: 60)], words: [
        IndexWord(text: "before", start: 4.2, end: 4.8), IndexWord(text: "split", start: 39.8, end: 40.4)
    ])])
    var judged = EditCuts.exposed(Fixture.diff(threeSentences, ripple))
    func clipped(_ kind: CutVerdict.Kind?) -> [ClippedWord] {
        judged[0].incoming?.verdict = kind.map { CutVerdict(kind: $0) }
        judged[0].outgoing?.verdict = CutVerdict(kind: .inPause)
        return EditCuts.clipped(judged, words: words)
    }
    checkEqual(clipped(.onSpeech).map(\.state), [.clipped], "a cut inside a word judged on speech clips it")
    checkEqual(clipped(.onSpeech).first?.word, "split", "the word is named")
    checkEqual(clipped(.quietSpot).map(\.state), [.maybeClipped], "on a quiet spot it is maybe clipped")
    checkEqual(clipped(.onSound).map(\.state), [.maybeClipped], "on other sound: maybe clipped")
    checkEqual(clipped(nil).map(\.state), [.maybeClipped], "not measured: maybe clipped, never clean")
    checkEqual(clipped(.fileEdge).map(\.state), [.maybeClipped], "at the file's own edge the word times still count: maybe clipped")
    check(clipped(.inPause).isEmpty, "a measured pause clips nothing, whatever the word times say")
    check(CutVerdict(kind: .inPause).isClean && !CutVerdict(kind: .quietSpot).isClean && !CutVerdict(kind: .unverified).isClean
          && !CutVerdict(kind: .fileEdge).isClean, "only a measured pause is clean, not the file's own edge")
}

/// One take "T", words one a second (0.2…0.8 of each second, "w0" … "w59"), and "x" across 4.8–5.3 s.
private let takeWords = WordRevision(revision: "r", assets: ["T": AssetWords(
    covered: [SourceSpan(start: 0, end: 60)],
    words: (0..<60).filter { $0 != 4 && $0 != 5 }.map { IndexWord(text: " w\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
        + [IndexWord(text: " x", start: 4.8, end: 5.3)]
)])

private func checkRepeatsJoinsAndCoverage() {
    // A passage cut inside "x" (its end at 5 s against silence), then duplicated: the copy's edges are new cuts.
    let passage = voice([Fixture.piece("a", "T", 0, 5, source: 0)])
    let doubled = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("a2", "T", 10, 15, source: 0)])
    var cuts = EditCuts.exposed(Fixture.diff(passage, doubled))
    checkEqual(cuts.map(\.place), [.gap, .filmEnd], "each edge before stands for one after: the copy's head and tail are new cuts")
    for index in cuts.indices { cuts[index].outgoing?.verdict = CutVerdict(kind: .onSpeech) }
    checkEqual(EditCuts.clipped(cuts, words: takeWords).map(\.word), ["x"], "the copy's tail cuts “x” again, its text trimmed")

    // A join inside one continuous stretch of the file (a split that put a fade at the join) is no cut.
    let whole = voice([Fixture.piece("n", "T", 0, 10, source: 0)])
    let faded = voice([Fixture.piece("n", "T", 0, 3.81, source: 0, tail: SnapshotEdge(fade: 0.016)),
                       Fixture.piece("m", "T", 3.81, 10, source: 3.81)])
    check(EditCuts.exposed(Fixture.diff(whole, faded)).isEmpty, "a join inside one continuous stretch of the file is no cut")

    // A cut that takes 4.9–5.1 s out of "x" splits it on both sides: named once.
    let inside = voice([Fixture.piece("n", "T", 0, 4.9, source: 0), Fixture.piece("m", "T", 4.9, 9.8, source: 5.1)])
    var both = EditCuts.exposed(Fixture.diff(whole, inside))
    both[0].outgoing?.verdict = CutVerdict(kind: .onSpeech)
    both[0].incoming?.verdict = CutVerdict(kind: .quietSpot)
    let named = EditCuts.clipped(both, words: takeWords)
    checkEqual(named.map(\.word), ["x"], "a word cut on both sides of one cut is named once")
    checkEqual(named.map(\.state), [.clipped], "with the clipped verdict")

    // Codex's probe: coverage only for the deleted middle sentence. The ripple's new join has no words on either side:
    // unknown, and the summary says so.
    let middleOnly = WordRevision(revision: "r", assets: ["T": AssetWords(covered: [SourceSpan(start: 20, end: 25)], words: [])])
    let ripple = voice([Fixture.piece("a", "T", 0, 5, source: 0), Fixture.piece("c", "T", 5, 10, source: 40)])
    let missing = EditReceipt.missingWords(Fixture.diff(threeSentences, ripple), words: middleOnly)
    check(missing.contains { $0.source.start <= 4 && $0.source.end >= 5 } && missing.contains { $0.source.start <= 40 && $0.source.end >= 41 },
          "the seconds around both sides of the new join are missing words: \(missing.map { [$0.source.start, $0.source.end] })")

    // Codex CXRCPT2 H: a fully indexed 10 s file asked for seconds 10–11, and music without words went to transcription.
    let indexed = WordRevision(revision: "r", assets: ["V": AssetWords(covered: [SourceSpan(start: 0, end: 10)], words: [])])
    let lastTwo = voice([Fixture.piece("v", "V", 0, 10, source: 0, role: "voice", mediaEnd: 10), Fixture.piece("n", "N", 10, 15, source: 0)])
    let lastAlone = voice([Fixture.piece("v", "V", 0, 10, source: 0, role: "voice", mediaEnd: 10)])
    let past = EditReceipt.missingWords(Fixture.diff(lastTwo, lastAlone), words: indexed)
    check(!past.contains { $0.asset == "V" }, "a side at the end of a fully indexed file asks for nothing past the file: \(past.map { [$0.source.start, $0.source.end] })")
    let bed = voice([Fixture.piece("m", "M", 0, 5, source: 0, role: "music"), Fixture.piece("m2", "M", 5, 10, source: 20, role: "music")])
    let bedCut = voice([Fixture.piece("m", "M", 0, 5, source: 0, role: "music")])
    check(EditReceipt.missingWords(Fixture.diff(bed, bedCut), words: .empty).isEmpty,
          "music carries no words: nothing of it is missing words, so nothing is transcribed")
}
