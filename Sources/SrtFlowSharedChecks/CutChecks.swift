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
    check(clipped(.inPause).isEmpty, "a measured pause clips nothing, whatever the word times say")
    check(CutVerdict(kind: .inPause).isClean && !CutVerdict(kind: .quietSpot).isClean && !CutVerdict(kind: .unverified).isClean,
          "only a measured pause (or the file's own edge) is clean")
}
