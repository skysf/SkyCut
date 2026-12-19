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
// - a copy of a page that moves into another copy's place keeps its movie; two copies that change places change what is shown there;
// - copies of one effect deleted and put in again, or cut and pasted with their shot, stand each for one that was there (the review's second
//   pass; ReceiptMomentRoundsChecks plays the same at random).

func runReceiptMomentLineageChecks() {
    checkTieOnASplitPiece()
    checkUntiedButThere()
    checkCopiesOfOneFile()
    checkWhichCopyIsWhich()
    checkLeftPieceTiedAgain()
    checkHandedOnKeepsItsHistory()
    checkMomentStaysOnTheFilm()
    checkBesideADissolve()
    checkDrawnPastItsOwnEdge()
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
    // The cut between the two halves moved past the tied second, and the tie taken off: the other half plays it now, where it was.
    let rolled = M.receipt(narrated(halves, tied: "nar2"), narrated([("nar", 2, 3.5, 0), ("nar2", 3.5, 5, 1.5)]))
    checkEqual(near(rolled), [], "a cut moved past it: the other half still plays it on the moment")
    checkEqual(ties(rolled), ["nar removed S.land"], "and it isn't tied to it")
    // Deleted: gone, also with another clip of the same file there all along.
    var two = tied
    two.tracks.append(Fixture.sound([Fixture.piece("other", "voice", 10, 13, source: 0, audioOnly: true)], lane: "a3", name: "A3"))
    var one = two
    one.tracks.removeAll { $0.lane == "a2" }
    one.ties = []
    checkEqual(near(M.receipt(two, one)), ["nar true"], "another copy that was there before doesn't stand for it")
}

/// A shot at `start` whose moments are `moments` page seconds in, and clips of one effect's file: (clip, when its first sound sits, the
/// moment it is tied to there). `others`: another file's clips, and pictures on V3.
private func ticked(_ clips: [(String, Double, String?)], moments: [(String, Double)], shot: String = "S", page: String = "list", start: Double = 0,
                    pictures: [SnapshotPiece] = []) -> EditSnapshot {
    var film = M.timeline([M.shot(shot, page: page, movie: page, start: start, end: start + 20, moments: moments)], fx: nil,
                          ties: clips.compactMap { clip in clip.2.map { M.tie(clip.0, shot: shot, moment: $0, anchor: clip.1, start: clip.1, end: clip.1 + 0.5) } })
    film.tracks.append(Fixture.sound(clips.map { Fixture.piece($0.0, "tick", $0.1, $0.1 + 0.5, source: 0, audioOnly: true) }.sorted { $0.start < $1.start },
                                     lane: "a1", name: "A1"))
    if !pictures.isEmpty { film.tracks.append(Fixture.picture(pictures, lane: "v3", name: "V3")) }
    return film
}

private func checkCopiesOfOneFile() {
    // A list re-timed and its ticks put in again: each new tick stands for the one tied to the same item, though another sat where it is.
    let list = ticked([("E1", 3, "item1"), ("E2", 4, "item2")], moments: [("item1", 3), ("item2", 4)])
    let again = M.receipt(list, ticked([("T1", 4, "item1"), ("T2", 6, "item2")], moments: [("item1", 4), ("item2", 6)], page: "list2"))
    checkEqual(ties(again), [], "the same ticks on the same items, put in again: no tie changed")
    checkEqual(near(again), [], "and none is off its item or gone")
    checkEqual(again.moments?.followed.map { "\($0.item) \($0.shift)" }, ["T1 1.0", "T2 2.0"], "each went with its own item")
    // A third item ticked too: it came with its tie.
    let more = M.receipt(list, ticked([("T1", 4, "item1"), ("T2", 6, "item2"), ("T3", 8, "item3")], moments: [("item1", 4), ("item2", 6), ("item3", 8)], page: "list2"))
    checkEqual(ties(more), [], "one added for a new item brings its own tie")
    // The shot and its ticks cut and pasted 20 s later, without their ties: each is still on its own moment.
    let three = [("a", 10.0), ("b", 12.0), ("c", 14.0)]
    let pasted = M.receipt(ticked([("E1", 10, "a"), ("E2", 12, "b"), ("E3", 14, "c")], moments: three),
                           ticked([("N1", 30, nil), ("N2", 32, nil), ("N3", 34, nil)], moments: three, shot: "S2", start: 20))
    checkEqual(ties(pasted), ["N1 removed S.a", "N2 removed S.b", "N3 removed S.c"], "pasted with their shot: each one's own tie went")
    checkEqual(near(pasted), [], "and each is on its moment")
    // Pasted without the shot, an untied one first among them: in time order.
    let moved = M.receipt(ticked([("E0", 8, nil), ("E1", 10, "a"), ("E2", 12, "b")], moments: three),
                          ticked([("N0", 28, nil), ("N1", 30, nil), ("N2", 32, nil)], moments: three))
    checkEqual(ties(moved), ["N1 removed S.a", "N2 removed S.b"], "pasted elsewhere in order, the untied one first")
    checkEqual(near(moved), ["N1 false", "N2 false"], "and off their moments")
    // Deleted while another copy is cut in two: the new half is that copy's, not the deleted one's.
    func cut(_ clips: [(String, Double, Double, Double)], tied: Bool) -> EditSnapshot {
        var film = ticked([], moments: three)
        film.tracks.append(Fixture.sound(clips.map { Fixture.piece($0.0, "voice", $0.1, $0.2, source: $0.3, audioOnly: true) }, lane: "a2", name: "A2"))
        if tied { film.ties = [M.tie("alt", moment: "b", anchor: 12, start: 11, end: 14)] }
        return film
    }
    let deleted = M.receipt(cut([("nar", 2, 5, 0), ("alt", 11, 14, 0)], tied: true), cut([("nar", 2, 2.5, 0), ("nar2", 2.5, 5, 0.5)], tied: false))
    checkEqual(near(deleted), ["alt true"], "a deleted copy is gone, whatever another copy's split made")
    checkEqual(ties(deleted), [], "and nobody else was untied")
    // One trimmed past its tied second while a new copy is added elsewhere: the trimmed one is still there.
    var short = ticked([("E1", 10, nil)], moments: three)
    short.tracks[short.tracks.count - 1] = Fixture.sound([Fixture.piece("E1", "tick", 10.2, 10.5, source: 0.2, audioOnly: true),
                                                          Fixture.piece("N", "tick", 25, 25.5, source: 0, audioOnly: true)], lane: "a1", name: "A1")
    let trimmed = M.receipt(ticked([("E1", 10, "a")], moments: three), short)
    checkEqual(ties(trimmed), ["E1 removed S.a"], "a copy beside it isn't what it was trimmed into")
    checkEqual(near(trimmed), ["E1 false"], "its tied second is trimmed out")
    // The other way round: one deleted while another copy, trimmed before, is pulled out to its start again.
    var pulled = ticked([("E1", 10, "a")], moments: three)
    pulled.tracks[pulled.tracks.count - 1] = Fixture.sound([Fixture.piece("E1", "tick", 10, 10.5, source: 0, audioOnly: true),
                                                            Fixture.piece("E2", "tick", 12.2, 12.5, source: 0.2, audioOnly: true)], lane: "a1", name: "A1")
    let whole = M.receipt(pulled, ticked([("E2", 12, nil)], moments: three))
    checkEqual(ties(whole) + near(whole), ["E1 true"], "a copy pulled out to its start isn't the deleted one")
    // A picture and its own sound cut and pasted: the picture stands for the picture.
    func both(_ picture: String, _ sound: String, at start: Double, tied: Bool) -> EditSnapshot {
        var film = ticked([], moments: three, pictures: [Fixture.piece(picture, "cam", start, start + 3, source: 0, link: "l")])
        film.tracks.append(Fixture.sound([Fixture.piece(sound, "cam", start, start + 3, source: 0, link: "l", audioOnly: true)], lane: "a3", name: "A3"))
        if tied { film.ties = [M.tie(picture, moment: "a", anchor: 10, start: start, end: start + 3)] }
        return film
    }
    checkEqual(ties(M.receipt(both("P", "Q", at: 10, tied: true), both("Y", "X", at: 16, tied: false))), ["Y removed S.a"], "its picture, not its sound")
}

/// What says which copy of a file one is, strongest first: each case reads wrong when its own step is left out.
private func checkWhichCopyIsWhich() {
    let items = [("a", 10.0), ("b", 12.0), ("c", 14.0)]
    /// Ticks at their own times, some tied at a distance from their item (`offset`), each playing its file from `source`.
    func film(_ clips: [(String, Double, (String, Double)?)], items now: [(String, Double)]? = nil, from source: [String: Double] = [:]) -> EditSnapshot {
        var result = ticked([], moments: now ?? items, page: now == nil ? "list" : "list2")
        func end(_ clip: (String, Double, (String, Double)?)) -> Double { clip.1 + 0.5 - (source[clip.0] ?? 0) }
        result.tracks[result.tracks.count - 1] = Fixture.sound(clips.sorted { $0.1 < $1.1 }.map {
            Fixture.piece($0.0, "tick", $0.1, end($0), source: source[$0.0] ?? 0, audioOnly: true)
        }, lane: "a1", name: "A1")
        result.ties = clips.compactMap { clip in
            clip.2.map { M.tie(clip.0, moment: $0.0, offset: $0.1, anchor: clip.1, start: clip.1, end: end(clip), source: source[clip.0] ?? 0) }
        }
        return result
    }
    // Two on one item, the second put in again: the same tie says it is that one.
    let second = M.receipt(film([("E1", 10, ("a", 0)), ("E2", 10.6, ("a", 0.6))]), film([("T2", 10.6, ("a", 0.6))]))
    checkEqual(ties(second), [], "the same tie: the one that had it")
    checkEqual(near(second), ["E1 true"], "and the other is gone")
    // Put in again at another distance from their items, in the other order: each is still its item's.
    let apart = M.receipt(film([("E1", 10, ("a", 0)), ("E2", 12, ("b", 0))]), film([("T2", 12.6, ("b", 0.6)), ("T1", 16.6, ("a", 0.6))], items: [("a", 16), ("b", 12)]))
    checkEqual(ties(apart), ["T2 changed S.b", "T1 changed S.a"], "tied to the same items at another distance")
    check(apart.moments?.ties.allSatisfy { $0.wasMoment == nil } == true, "each to its own item as before: \(String(describing: apart.moments?.ties))")
    // The same page twice, a tick on "land" of each, and only the second one's put in again: it is still the second shot's.
    func twice(_ clips: [(String, Double, String, Double)]) -> EditSnapshot {
        let shots = [M.shot("S1", start: 0, end: 10, moments: [("land", 4)]), M.shot("S2", start: 10, end: 20, moments: [("land", 4)])]
        var result = M.timeline(shots, fx: nil, ties: clips.map { M.tie($0.0, shot: $0.2, offset: $0.3, anchor: $0.1, start: $0.1, end: $0.1 + 0.5) })
        result.tracks.append(Fixture.sound(clips.map { Fixture.piece($0.0, "tick", $0.1, $0.1 + 0.5, source: 0, audioOnly: true) }, lane: "a1", name: "A1"))
        return result
    }
    let page = M.receipt(twice([("E1", 4, "S1", 0), ("E2", 14, "S2", 0)]), twice([("T2", 14.6, "S2", 0.6)]))
    checkEqual(ties(page) + near(page), ["T2 changed S2.land", "E1 true"], "tied to the same shot's moment")
    check(page.moments?.ties.first?.wasMoment == nil, "and it was: \(String(describing: page.moments?.ties))")
    // Another shot in place of the list, and the ticks put in again, each where the next one was: each is still the one of its item's name.
    func listed(_ ticks: [String], shot: String, page: String, from first: Double) -> EditSnapshot {
        let items = ["item1", "item2", "item3"].enumerated().map { ($0.element, first + Double($0.offset)) }
        return ticked(zip(ticks, items).map { ($0, $1.1, $1.0) }, moments: items, shot: shot, page: page)
    }
    let replaced = M.receipt(listed(["E1", "E2", "E3"], shot: "S", page: "list", from: 2), listed(["T1", "T2", "T3"], shot: "N", page: "other", from: 3))
    checkEqual(replaced.moments?.ties.map { "\($0.item) \($0.change.rawValue) \($0.wasMoment ?? "") to \($0.shot).\($0.moment)" },
               ["T1 changed item1 to N.item1", "T2 changed item2 to N.item2", "T3 changed item3 to N.item3"], "another shot's moment of the same name")
    // The last two pasted along with the list, the first deleted: they are the ones on their items.
    let along = M.receipt(film([("E1", 10, ("a", 0)), ("E2", 12, ("b", 0)), ("E3", 14, ("c", 0))]),
                          film([("N2", 15, nil), ("N3", 17, nil)], items: [("a", 13), ("b", 15), ("c", 17)]))
    checkEqual(ties(along), ["N2 removed S.b", "N3 removed S.c"], "as far from its item as it was")
    checkEqual(near(along), ["E1 true"], "and only the deleted one is gone")
    // An untied one pasted where it was, a tied one before it deleted.
    let there = M.receipt(film([("E1", 10, ("a", 0)), ("E0", 17, nil)]), film([("N0", 17, nil)]))
    checkEqual(ties(there) + near(there), ["E1 true"], "where it was: the one that was there")
    // One cut in two and its right part dragged away, a tied one before it deleted: the part is a part, not the deleted one.
    func cut(_ clips: [(String, Double, Double, Double)], tied: Bool) -> EditSnapshot {
        var result = film([])
        result.tracks[result.tracks.count - 1] = Fixture.sound(clips.map { Fixture.piece($0.0, "voice", $0.1, $0.2, source: $0.3, audioOnly: true) }, lane: "a1", name: "A1")
        if tied { result.ties = [M.tie("alt", moment: "a", anchor: 10, start: 9, end: 12)] }
        return result
    }
    let part = M.receipt(cut([("alt", 9, 12, 0), ("nar", 20, 23, 0)], tied: true), cut([("nar", 20, 20.5, 0), ("nar2", 40, 42.5, 0.5)], tied: false))
    checkEqual(ties(part) + near(part), ["alt true"], "a part of the clip that lost it")
    // Two tied by different seconds, the first playing only the later one; one copy is left: it stands for one of them, not both.
    let one = M.receipt(film([("E1", 10, ("a", 0)), ("E2", 12, ("b", 0))], from: ["E1": 0.2]), film([("N", 30, nil)]))
    checkEqual(ties(one), ["N removed S.b"], "one copy stands for one")
    checkEqual(near(one), ["E1 true", "N false"], "the other is gone")
    // Tied by its first second and by a later one, the second without its head. The first deleted, the second put in again whole with its
    // very tie (Codex CXSHOTS8 R1): that tie says whose it is, at every second of it.
    let rebuilt = M.receipt(film([("E1", 10, ("a", 0)), ("E2", 12, ("b", 0))], from: ["E2": 0.2]), {
        var after = film([("N", 11.8, nil)])
        after.ties = [M.tie("N", moment: "b", anchor: 12, start: 11.8, end: 12.3)]
        return after
    }())
    checkEqual(ties(rebuilt), [], "the same tie at a later second: still that one's")
    checkEqual(near(rebuilt), ["E1 true"], "and only the deleted one is gone")
}

private func checkLeftPieceTiedAgain() {
    // Split before its tied second, then its left piece tied to another moment: the right piece kept the tie, the left one has a new one.
    let whole = narrated([("nar", 2, 5, 0)], tied: "nar")
    var split = narrated([("nar", 2, 2.5, 0), ("nar2", 2.5, 5, 0.5)], tied: "nar2")
    split.ties.append(M.tie("nar", moment: "crack", offset: 0.5, anchor: 2, start: 2, end: 2.5))
    checkEqual(ties(M.receipt(whole, split)), ["nar made S.crack"], "the tie went with the right piece, the left one got its own")
    // The same for a line cut at its tied second.
    func lines(_ list: [(String, Double, Double)], _ tied: [SnapshotTie]) -> EditSnapshot {
        M.timeline([M.shot()], fx: nil, ties: tied, subtitles: list.map { SnapshotCue(id: $0.0, start: $0.1, end: $0.2, text: $0.0) })
    }
    let line = lines([("L", 2, 4)], [M.tie("L", kind: "subtitle", anchor: 3, start: 2, end: 4)])
    let halves = lines([("L", 2, 3), ("L2", 3, 4)], [M.tie("L", kind: "subtitle", moment: "crack", offset: 0.5, anchor: 2, start: 2, end: 3),
                                                   M.tie("L2", kind: "subtitle", anchor: 3, start: 3, end: 4)])
    checkEqual(ties(M.receipt(line, halves)), ["L made S.crack"], "and a line's halves")
    // The line deleted and a title tied to the same moment put where it was: no half of it.
    var titled = M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", anchor: 3, start: 3, end: 3.5)])
    titled.items = [SnapshotItem(kind: .text, id: "T", start: 3, end: 3.5, settings: "t")]
    checkEqual(near(M.receipt(line, titled)), ["L true"], "a title in a deleted line's place isn't its half")
    // Both halves tied, the cut put back: the whole holds both seconds and keeps the one it has.
    var two = narrated([("nar", 2, 2.5, 0), ("nar2", 2.5, 5, 0.5)], tied: "nar2")
    two.ties.append(M.tie("nar", moment: "crack", offset: 0.5, anchor: 2, start: 2, end: 2.5))
    checkEqual(ties(M.receipt(two, whole)), ["nar removed S.crack"], "put back with the right piece's tie, its own went")
    // Both tied to "land": the whole is tied to it still.
    two.ties[1] = M.tie("nar", offset: -1, anchor: 2, start: 2, end: 2.5)
    checkEqual(ties(M.receipt(two, whole)), [], "made whole on the moment both halves were tied to: nothing untied")
    // Its tied half untied and dragged away, the left one tied to "crack": who holds the second that was on "land" is off it.
    var dragged = narrated([("nar", 2, 2.5, 0), ("nar2", 8, 10.5, 0.5)])
    dragged.ties = [M.tie("nar", moment: "crack", offset: 0.5, anchor: 2, start: 2, end: 2.5)]
    let away = M.receipt(whole, dragged)
    checkEqual(ties(away), ["nar made S.crack", "nar2 removed S.land"], "the left piece's new tie, the right piece's old one")
    checkEqual(near(away), ["nar2 false"], "and the right piece is off it")
    // Trimmed past its tied second and tied again: it has another tie now, not a first one.
    var short = narrated([("nar", 3.5, 5, 1.5)])
    short.ties = [M.tie("nar", moment: "crack", offset: 2, anchor: 3.5, start: 3.5, end: 5, source: 1.5)]
    let again = M.receipt(whole, short)
    checkEqual(ties(again), ["nar changed S.crack"], "trimmed past its tied second and tied again")
    checkEqual(again.moments?.ties.first?.wasMoment, "land", "it was tied to the other moment")
    // Trimmed past its tied second, its tie kept, and the rest of the file added beside it again: still its own tie, nobody else's.
    var kept = M.tie("nar", anchor: 3, start: 2, end: 2.5), beside = narrated([("nar", 2, 2.5, 0), ("rest", 2.5, 5, 0.5)])
    kept.anchorAt = nil
    beside.ties = [kept]
    checkEqual(ties(M.receipt(whole, beside)), [], "a tie kept past a trim is the same tie, whoever plays its second")
    // Untied where it stands: still on it.
    checkEqual(near(M.receipt(whole, narrated([("nar", 2, 5, 0)]))), [], "untied where it stands it is still on its moment")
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

private func checkDrawnPastItsOwnEdge() {
    // The shot's own span on V1 is 5–10 s (page seconds 0–5); a 1 s dissolve at each end renders it from 4.5 to 10.5 s. Its movie is
    // `length` s long: past either of its ends the transition holds its first or last frame.
    let dissolve = SnapshotEdge(transition: 1, kind: "crossFade")
    func film(_ shot: SnapshotShot) -> EditSnapshot {
        var snapshot = Fixture.snapshot([Fixture.picture([
            Fixture.piece("a", "A", 0, 5.5, source: 0, tail: dissolve),
            Fixture.piece("S", shot.page, 4.5, 10.5, source: -0.5, head: dissolve, tail: dissolve, own: SourceSpan(start: 0, end: 5)),
            Fixture.piece("b", "B", 9.5, 14.5, source: 0, head: dissolve)
        ])])
        snapshot.shots = [shot]
        return snapshot
    }
    func drawn(_ from: Double, _ to: Double, length: Double) -> [SourceSpan]? {
        let part = SnapshotComposite(base: "d1", redrawn: [SourceSpan(start: from, end: to)], length: length)
        return M.receipt(film(M.shot(start: 5, end: 10, track: "V1", digest: "d1")), film(M.shot(page: "glass2", movie: "m2", start: 5, end: 10, track: "V1", composite: part)))
            .changes.first { $0.clip == "S" }?.redrawn
    }
    checkEqual(drawn(3, 5, length: 5), [SourceSpan(start: 8, end: 10.5)], "a movie drawn again to its end: the frame the dissolve holds too")
    checkEqual(drawn(5, 8, length: 8), [SourceSpan(start: 10, end: 10.5)], "drawn again only where the dissolve shows it")
    checkEqual(drawn(0, 1, length: 5), [SourceSpan(start: 4.5, end: 6)], "drawn again from its start: the frame held before it too")
    checkEqual(drawn(3, 4, length: 5), [SourceSpan(start: 8, end: 9)], "drawn again before its end: not the frames held")
    checkEqual(drawn(6, 8, length: 8), [], "drawn again where nothing shows it")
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
