import Foundation
import SrtFlowShared

private typealias M = MomentCase

// Ties and what sits on a moment, followed through what a round cuts, pastes and puts back (the fresh review of Codex CXSHOTS5's fix
// round, 2026-12-19): the material that was tied is asked for, never only the clip's id.
// - a tie made on a piece the same round split off is told, a copy added with its own tie is the copy's addition;
// - a tied clip cut and pasted, split and untied, or whole again after an undo is still there: untied, on its moment or off it, not gone;
// - a tie a split handed to another piece keeps its history: what followed is explained, what was off already is not said again;
// - a moment that stays at its time on the film didn't move, wherever its page has it;
// - a shot beside a dissolve that was drawn again in part changed by itself, not by its neighbour;
// - a copy of a page that moves into another copy's place keeps its movie; two copies that change places change what is shown there.

func runReceiptMomentLineageChecks() {
    checkTieOnASplitPiece()
    checkUntiedButThere()
    checkHandedOnKeepsItsHistory()
    checkMomentStaysOnTheFilm()
    checkBesideADissolve()
    checkCopiesChangePlaces()
}

/// "<item> <change> <shot>.<moment>" of each tie the receipt lists.
private func ties(_ receipt: EditReceipt) -> [String] {
    (receipt.moments?.ties ?? []).map { "\($0.item) \($0.change.rawValue) \($0.shot).\($0.moment)" }
}

/// "<item> <gone>" of each item no longer on a moment.
private func near(_ receipt: EditReceipt) -> [String] { (receipt.moments?.nearMoment ?? []).map { "\($0.item) \($0.gone == true)" } }

/// A narration on A2 in pieces (clip, start, end, its media's second there), the shot at 1 s; `tied`: the piece whose second 1 is tied to
/// "land" (`land` page seconds in: 3 s on the film by default), and what moves with it.
private func narrated(_ pieces: [(String, Double, Double, Double)], tied: String? = nil, land: Double = 2, page: String = "glass",
                      lines: [SnapshotCue] = [], followers: [SnapshotFollower] = []) -> EditSnapshot {
    let holder = pieces.first { $0.0 == tied }
    var snapshot = M.timeline([M.shot(page: page, movie: page, moments: [("crack", 0.5), ("land", land)])], fx: nil,
                              ties: holder.map { [M.tie($0.0, anchor: $0.1 + 1 - $0.3, start: $0.1, end: $0.2, source: $0.3, followers: followers)] } ?? [],
                              subtitles: lines)
    snapshot.tracks.append(Fixture.sound(pieces.map { Fixture.piece($0.0, "voice", $0.1, $0.2, source: $0.3, audioOnly: true) }, lane: "a2", name: "A2"))
    return snapshot
}

private func checkTieOnASplitPiece() {
    let whole = narrated([("nar", 2, 5, 0)]), pieces = [("nar", 2.0, 2.5, 0.0), ("nar2", 2.5, 5.0, 0.5)]
    let made = M.receipt(whole, narrated(pieces, tied: "nar2"))
    checkEqual(ties(made), ["nar2 made S.land"], "a piece split off and tied where it stands: the tie is told")
    check(made.counts.changed == 1 && !made.summary.hasPrefix("No changes."), "and counted: \(made.summary)")
    // A copy added beside it with its own tie: the copy is what the round added.
    var copied = narrated([("nar", 2, 5, 0)])
    copied.tracks.append(Fixture.sound([Fixture.piece("copy", "voice", 2, 5, source: 0, audioOnly: true)], lane: "a3", name: "A3"))
    copied.ties = [M.tie("copy", anchor: 3, start: 2, end: 5)]
    checkEqual(ties(M.receipt(whole, copied)), [], "an added clip's own tie came with it")
    // A line split at "land" and its second half tied.
    func lines(_ list: [(String, Double, Double)], tied: String? = nil) -> EditSnapshot {
        let holder = list.first { $0.0 == tied }
        return M.timeline([M.shot()], fx: nil, ties: holder.map { [M.tie($0.0, kind: "subtitle", anchor: 3, start: $0.1, end: $0.2)] } ?? [],
                          subtitles: list.map { SnapshotCue(id: $0.0, start: $0.1, end: $0.2, text: $0.0) })
    }
    checkEqual(ties(M.receipt(lines([("L", 2, 4)]), lines([("L", 2, 3), ("L2", 3, 4)], tied: "L2"))), ["L2 made S.land"],
               "half a line tied as it is split off")
}

private func checkUntiedButThere() {
    // The tied narration cut and pasted in its place, a new clip without a tie; then pasted two seconds later.
    let tied = narrated([("nar", 2, 5, 0)], tied: "nar")
    let pasted = M.receipt(tied, narrated([("N", 2, 5, 0)]))
    checkEqual(near(pasted), [], "pasted in its place it is there, on the moment")
    checkEqual(ties(pasted), ["N removed S.land"], "and no longer tied")
    checkEqual(near(M.receipt(tied, narrated([("N", 4, 7, 0)]))), ["N false"], "pasted elsewhere: off it, not gone")
    // A split and its tie undone together: the whole narration plays that second again.
    let halves = [("nar", 2.0, 2.5, 0.0), ("nar2", 2.5, 5.0, 0.5)]
    let undone = M.receipt(narrated(halves, tied: "nar2"), narrated([("nar", 2, 5, 0)]))
    checkEqual(near(undone), [], "put back whole, what was tied is there, on the moment")
    checkEqual(ties(undone), ["nar removed S.land"], "untied")
    // Split before its tied second and untied: the right piece plays it, where it was.
    let untied = M.receipt(tied, narrated(halves))
    checkEqual(near(untied), [], "the piece that plays its tied second still sits on the moment")
    checkEqual(ties(untied), ["nar2 removed S.land"], "untied")
    // Deleted: gone, also with another clip of the same file there all along.
    var two = tied
    two.tracks.append(Fixture.sound([Fixture.piece("other", "voice", 10, 13, source: 0, audioOnly: true)], lane: "a3", name: "A3"))
    var one = two
    one.tracks.removeAll { $0.lane == "a2" }
    one.ties = []
    checkEqual(near(M.receipt(two, one)), ["nar true"], "another copy that was there before doesn't stand for it")
}

private func checkHandedOnKeepsItsHistory() {
    // Split before its tied second while a re-render moves "land" half a second later: the right piece and its line followed.
    let line = SnapshotCue(id: "L", start: 3.2, end: 3.8, text: "it lands")
    var moved = line
    (moved.start, moved.end) = (3.7, 4.3)
    let follower = [SnapshotFollower(id: "L", kind: "subtitle")]
    let split = M.receipt(narrated([("nar", 2, 5, 0)], tied: "nar", lines: [line], followers: follower),
                          narrated([("nar", 2, 2.5, 0), ("nar2", 3, 5.5, 0.5)], tied: "nar2", land: 2.5, page: "amber", lines: [moved], followers: follower))
    checkEqual(split.moments?.followed.map { "\($0.item) \($0.shift)" }, ["L 0.5", "nar2 0.5"], "the piece that took the tie followed, its line with it")
    check(split.items.isEmpty, "so the line is no unexplained change: \(split.items)")
    checkEqual(ties(split), [], "and the tie is the same one")
    // Off its moment by 0.3 s already, then only split: nothing new.
    let off = M.receipt(narrated([("nar", 2.3, 5.3, 0)], tied: "nar"), narrated([("nar", 2.3, 2.8, 0), ("nar2", 2.8, 5.3, 0.5)], tied: "nar2"))
    check(off.moments == nil, "an offness that was there before the split is not said again: \(String(describing: off.moments))")
}

private func checkMomentStaysOnTheFilm() {
    // The page's "land" comes half a second later and the shot starts half a second earlier (set_motion hit, hit_at): at 12 s both times.
    let before = M.timeline([M.shot(start: 10, end: 15, moments: [("land", 2)], hit: 2)], fx: nil)
    let after = M.timeline([M.shot(page: "amber", movie: "m2", start: 9.5, end: 14.5, moments: [("land", 2.5)], hit: 2.5)], fx: nil)
    check(M.receipt(before, after).moments == nil, "a moment at its time on the film didn't move: \(String(describing: M.receipt(before, after).moments))")
}

private func checkBesideADissolve() {
    // V1: a picture, a 1 s dissolve, the shot. Its frames from page second 3 on are drawn again over its own movie.
    let dissolve = SnapshotEdge(transition: 1, kind: "crossFade")
    func film(_ shot: SnapshotShot, picture: String = "A") -> EditSnapshot {
        var snapshot = Fixture.snapshot([Fixture.picture([Fixture.piece("a", picture, 0, 5.5, source: 0, tail: dissolve),
                                                          Fixture.piece("S", shot.page, 4.5, 9.5, source: 0, head: dissolve)])])
        snapshot.shots = [shot]
        return snapshot
    }
    let before = film(M.shot(start: 4.5, end: 9.5, track: "V1", digest: "d1"))
    let part = M.shot(page: "glass2", movie: "m2", start: 4.5, end: 9.5, track: "V1", composite: SnapshotComposite(base: "d1", redrawn: [SourceSpan(start: 3, end: 5)]))
    let change = M.receipt(before, film(part)).changes.first { $0.clip == "S" }
    check(change?.kind == .changed && change?.neighbour == nil && change?.redrawn == [SourceSpan(start: 7.5, end: 9.5)],
          "a part render beside a dissolve changed its own frames: \(String(describing: change))")
    let swapped = M.receipt(before, film(M.shot(start: 4.5, end: 9.5, track: "V1", digest: "d1"), picture: "B")).changes.first { $0.clip == "a" }
    check(swapped?.kind == .changed && swapped?.neighbour == nil, "another file in a clip beside a dissolve is its own change: \(String(describing: swapped))")
}

private func checkCopiesChangePlaces() {
    // Two copies of one page, one drawn with a simpler method. The first is deleted and the other put in its place: it wasn't drawn again.
    func film(_ shots: [SnapshotShot]) -> EditSnapshot { M.timeline(shots.sorted { $0.start < $1.start }, fx: nil) }
    func a(at start: Double) -> SnapshotShot { M.shot("A", start: start, end: start + 5) }
    func b(at start: Double) -> SnapshotShot { M.shot("B", movie: "m2", start: start, end: start + 5) }
    let closed = M.receipt(film([a(at: 1), b(at: 10)]), film([b(at: 1)]))
    check(closed.moments?.drawnAgain.isEmpty ?? true, "a copy put in another's place keeps its movie: \(String(describing: closed.moments?.drawnAgain))")
    // They change places: the page is where it was both times, each time under the other movie, so neither place is unchanged.
    let swapped = M.receipt(film([a(at: 1), b(at: 10)]), film([b(at: 1), a(at: 10)]))
    check(swapped.unchanged.runs == 0 && !swapped.summary.hasPrefix("No changes."), "copies with two movies that change places are a change: \(swapped.summary)")
}
