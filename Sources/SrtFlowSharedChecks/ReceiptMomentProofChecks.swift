import Foundation
import SrtFlowShared

private typealias M = MomentCase

// What the receipt's moments section may claim (Codex CXSHOTS5, 2026-12-19): each claim held against the state that proves it.
// - ties: made, removed or changed without anything moving, each a change with its own row; a split's hand-over (of the shot, of the
//   tied clip or line) and its undo no change, and never a cover for one item untied while another is tied in its place;
// - moments across splits, joins and a shot pasted elsewhere: no moment new, gone or moved when nothing of it changed; two copies of a
//   page stay two;
// - unchanged and drawn again: never unchanged when any of its frames came from another movie, whichever clip plays them; why only as
//   far as both records say;
// - followed: the item itself moved, by as much as its moment; a line or translation that moves with it only when it did too;
// - gone: only what is nowhere on the timeline any more (a picture dragged to V1 is still there);
// - on a moment: before and after each judged on its own (half a frame), so crossing it is told, staying inside it isn't; a V1 cut is
//   the same cut after one of its clips was split;
// - the page's hit is a moment for ties and for what sits on it, and no moment of the page's own list.

func runReceiptMomentProofChecks() {
    checkTieChanges()
    checkTieHandedOn()
    checkJoinChangesNothing()
    checkHalvesApart()
    checkCopiesAndPastes()
    checkReplacedByAnotherMovie()
    checkFollowedIsMeasured()
    checkGoneIsGone()
    checkOnAndOffEachSide()
    checkCutAfterASplit()
    checkHit()
}

/// The moments section of the receipt's JSON, as the AI reads it.
private func section(_ receipt: EditReceipt) -> [String: Any] { M.json(receipt)["moments"] as? [String: Any] ?? [:] }

/// The tie changes the JSON lists: "<item> <change> <shot>.<moment>".
private func ties(_ receipt: EditReceipt) -> [String] {
    (section(receipt)["ties"] as? [[String: Any]] ?? []).map { "\($0["item"] ?? "") \($0["change"] ?? "") \($0["shot"] ?? "").\($0["moment"] ?? "")" }
}

private let title = SnapshotItem(kind: .text, id: "T", start: 3, end: 4, settings: "t")

// MARK: B1: ties made, removed or changed without a move

private func checkTieChanges() {
    let tied = [M.tie("T", kind: "text", anchor: 3, start: 3, end: 4)]
    let free = M.timeline([M.shot()], fx: nil, items: [title]), bound = M.timeline([M.shot()], fx: nil, ties: tied, items: [title])
    // set_motion ties: nothing moves, and the film follows another way from now on.
    let made = M.receipt(free, bound)
    checkEqual(ties(made), ["T made S.land"], "a tie made without a move is told")
    checkEqual(made.counts.changed, 1, "and counted as a change")
    check(!made.summary.hasPrefix("No changes."), "the summary line doesn't say nothing changed: \(made.summary)")
    check(!made.allSpots.isEmpty, "and it has its row")
    let removed = M.receipt(bound, free)
    checkEqual(ties(removed), ["T removed S.land"], "a tie removed is told")
    checkEqual(removed.counts.changed, 1, "and counted")
    let other = M.receipt(bound, M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", moment: "crack", offset: 1.5, anchor: 3, start: 3, end: 4)],
                                           items: [title]))
    checkEqual(ties(other), ["T changed S.crack"], "a tie to another moment is told")
    // Put half a second earlier and tied where it stands: the same moment at the same offset, by another second of the title.
    let second = M.receipt(bound, M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", anchor: 3, start: 2.5, end: 3.5)],
                                             items: [SnapshotItem(kind: .text, id: "T", start: 2.5, end: 3.5, settings: "t")]))
    checkEqual(ties(second), ["T changed S.land"], "a tie by another second of the item is told")
    // Nothing about ties changed: nothing said.
    check(M.receipt(bound, bound).moments == nil, "a tie kept as it was is no change")
    // The shot split at 2 s: the tie names the piece that shows its moment now; the same tie.
    let split = M.timeline([M.shot(end: 2), M.shot("S2", start: 2, end: 6, source: 1)], fx: nil,
                           ties: [M.tie("T", kind: "text", shot: "S2", anchor: 3, start: 3, end: 4)], items: [title])
    checkEqual(ties(M.receipt(bound, split)), [], "a split of the shot re-points the tie: no change")
    checkEqual(ties(M.receipt(split, bound)), [], "nor does undoing it")
}

/// A narration on A2 from 2 s, tied at its own second 1 to "land" (3 s); `pieces`: (clip, start, end, its media's second at its start).
private func narrated(_ pieces: [(String, Double, Double, Double)], tied: String) -> EditSnapshot {
    let holder = pieces.first { $0.0 == tied }
    var snapshot = M.timeline([M.shot()], fx: nil, ties: holder.map { [M.tie(tied, anchor: 3, start: $0.1, end: $0.2, source: $0.3)] } ?? [])
    snapshot.tracks.append(Fixture.sound(pieces.map { Fixture.piece($0.0, "voice", $0.1, $0.2, source: $0.3, audioOnly: true) }, lane: "a2", name: "A2"))
    return snapshot
}

private func checkTieHandedOn() {
    // The tied narration split before its tied second: the right piece holds it now, and its tie with it.
    let whole = narrated([("nar", 2, 5, 0)], tied: "nar")
    let split = narrated([("nar", 2, 2.5, 0), ("nar2", 2.5, 5, 0.5)], tied: "nar2")
    check(M.receipt(whole, split).moments == nil, "a split hands the tie to the piece that holds its second: \(String(describing: M.receipt(whole, split).moments))")
    check(M.receipt(split, whole).moments == nil, "undoing it hands it back")
    // Its head cut off: the old clip is gone, its tied second still there and tied.
    let headless = M.receipt(whole, narrated([("nar2", 2.5, 5, 0.5)], tied: "nar2"))
    check(headless.moments == nil, "what sits on the moment is still there, and tied: \(String(describing: headless.moments))")
    // A line split at "land": its second half holds the tied second, counted from its own start.
    func lines(_ list: [(String, Double, Double)], tied: String) -> EditSnapshot {
        let holder = list.first { $0.0 == tied }!
        return M.timeline([M.shot()], fx: nil, ties: [M.tie(tied, kind: "subtitle", anchor: 3, start: holder.1, end: holder.2)],
                          subtitles: list.map { SnapshotCue(id: $0.0, start: $0.1, end: $0.2, text: $0.0) })
    }
    let line = lines([("L", 2, 4)], tied: "L"), halves = lines([("L", 2, 3), ("L2", 3, 4)], tied: "L2")
    check(M.receipt(line, halves).moments == nil && M.receipt(halves, line).moments == nil, "a line's split and its undo too")
    // One title untied and another tied in its place, both there all along: two changes, not one tie handed on.
    let two = [title, SnapshotItem(kind: .text, id: "U", start: 3, end: 4, settings: "u")]
    func one(_ tied: String) -> EditSnapshot { M.timeline([M.shot()], fx: nil, ties: [M.tie(tied, kind: "text", anchor: 3, start: 3, end: 4)], items: two) }
    checkEqual(Set(ties(M.receipt(one("T"), one("U")))), ["T removed S.land", "U made S.land"], "another item tied in its place is told, both of them")
    // A copy of the narration added and tied, the old one untied where it is: the old one's tie went.
    let copied = M.receipt(whole, {
        var after = narrated([("nar", 2, 5, 0)], tied: "none")
        after.tracks.append(Fixture.sound([Fixture.piece("copy", "voice", 2, 5, source: 0, audioOnly: true)], lane: "a3", name: "A3"))
        after.ties = [M.tie("copy", anchor: 3, start: 2, end: 5)]
        return after
    }())
    checkEqual(ties(copied), ["nar removed S.land"], "a copy tied in its place doesn't hide that its own tie went")
}

// MARK: B3: continuous pieces matched both ways

private func checkJoinChangesNothing() {
    // The split undone: the shot is whole again, its moments where they were.
    let whole = M.timeline([M.shot()], fx: nil), split = M.timeline([M.shot(end: 2), M.shot("S2", start: 2, end: 6, source: 1)], fx: nil)
    check(M.receipt(split, whole).moments == nil, "undoing a split changes no moment: \(String(describing: M.receipt(split, whole).moments))")
    check(M.receipt(whole, split).moments == nil, "nor does the split")
    // Both pieces under new ids (an undo that rebuilt them, a paste in place): still the same placement.
    let renamed = M.timeline([M.shot("N1", end: 2.5), M.shot("N2", start: 2.5, end: 6, source: 1.5)], fx: nil)
    check(M.receipt(split, renamed).moments == nil, "pieces that show the same seconds at the same place are the same shot")
}

private func checkHalvesApart() {
    // A freeze (or a clip inserted) at 2 s: the right half moves 1 s later with "land" on it, 3 → 4 s; the tied title goes along, an untied
    // one stays. The moment is the same one, carried: not trimmed out of the left half and new in the right one.
    func title(_ id: String, at start: Double) -> SnapshotItem { SnapshotItem(kind: .text, id: id, start: start, end: start + 1, settings: id) }
    let whole = M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", anchor: 3, start: 3, end: 4)], items: [title("T", at: 3), title("U", at: 3)])
    let apart = M.timeline([M.shot(end: 2), M.shot("S2", start: 3, end: 7, source: 1)], fx: nil,
                           ties: [M.tie("T", kind: "text", shot: "S2", anchor: 4, start: 4, end: 5)], items: [title("T", at: 4), title("U", at: 3)])
    for (name, made, shift) in [("a freeze", M.receipt(whole, apart), 1.0), ("its undo", M.receipt(apart, whole), -1.0)] {
        let moments = made.moments
        check(moments?.moved.isEmpty ?? false && moments?.appeared.isEmpty ?? false && moments?.gone.isEmpty ?? false
                && moments?.notShown.isEmpty ?? false && moments?.ties.isEmpty ?? false,
              "\(name) carries the moment and its tie, neither new nor gone: \(String(describing: moments))")
        checkEqual(moments?.followed, [FollowedItem(item: "T", kind: "text", moment: "land", shift: shift)], "\(name): the tied title went along")
        check(made.items.isEmpty, "\(name): explained, no item retimed: \(made.items)")
    }
    checkEqual(M.receipt(whole, apart).moments?.nearMoment.map(\.item), ["U"], "the untied title that stayed is off it")
    // The right half's start pulled out by 0.2 s as it is moved: still that half.
    let longer = M.timeline([M.shot(end: 2), M.shot("S2", start: 2.8, end: 7, source: 0.8)], fx: nil)
    check(M.receipt(M.timeline([M.shot()], fx: nil), longer).moments == nil, "a half pulled out a little longer is still that half")
    // Split at 2 s and the right half rendered again with another page, whose "land" comes half a second earlier: it moved.
    let redone = M.receipt(whole, M.timeline([M.shot(end: 2), M.shot("S2", page: "amber", movie: "m2", start: 2, end: 6, source: 1, moments: [("land", 1.5)])],
                                             fx: nil, ties: [M.tie("T", kind: "text", shot: "S2", anchor: 2.5, start: 2.5, end: 3.5)],
                                             items: [title("T", at: 2.5), title("U", at: 3)]))
    checkEqual(redone.moments?.moved, [MovedMoment(shot: "S2", moment: "land", from: 3, to: 2.5)], "half a shot rendered again moves its moment")
    check(redone.moments?.notShown.isEmpty ?? false && redone.moments?.appeared.isEmpty ?? false && redone.moments?.ties.isEmpty ?? false,
          "not trimmed out of the other half, nor new: \(String(describing: redone.moments))")
    checkEqual(redone.moments?.followed.map(\.item), ["T"], "and what is tied to it followed it")
}

private func checkCopiesAndPastes() {
    // Cut and pasted 9 s later, a new clip: the shot moved whole, none of its moments is new or gone.
    let before = M.timeline([M.shot()], fx: nil)
    let pasted = M.receipt(before, M.timeline([M.shot("N", start: 10, end: 15)], fx: nil))
    check(pasted.moments == nil, "a shot pasted elsewhere keeps its moments: \(String(describing: pasted.moments))")
    // Two copies of one page, the first deleted: its moments are gone, the other copy's untouched.
    let copies = [M.shot(), M.shot("C", start: 10, end: 15)]
    let one = M.receipt(M.timeline(copies, fx: nil), M.timeline([copies[1]], fx: nil)).moments
    checkEqual(one?.gone.map { "\($0.shot).\($0.moment)" }, ["S.crack", "S.land"], "a copy deleted takes its own moments")
    check(one?.notShown.isEmpty ?? false && one?.moved.isEmpty ?? false && one?.appeared.isEmpty ?? false, "and none of the other's")
    // A copy that never showed "land" (trimmed before it) stays: "land" is gone with the copy that showed it, not trimmed out of this one.
    let short = M.shot("C", start: 10, end: 11)
    let hidden = M.receipt(M.timeline([copies[0], short], fx: nil), M.timeline([short], fx: nil)).moments
    checkEqual(hidden?.gone.map(\.moment), ["crack", "land"], "gone, not trimmed out of a copy that never showed it")
    check(hidden?.notShown.isEmpty ?? false, "nothing was trimmed: \(String(describing: hidden?.notShown))")
    // The shot trimmed before "land" while a whole copy of it is added: trimmed out of it, and new in the copy.
    let beside = M.receipt(before, M.timeline([M.shot(end: 2), M.shot("C", start: 10, end: 15)], fx: nil)).moments
    checkEqual(beside?.notShown.map { "\($0.shot).\($0.moment)" }, ["S.land"], "a copy beside it doesn't hide that it was trimmed out")
    checkEqual(beside?.appeared.map { "\($0.shot).\($0.moment)" }, ["C.crack", "C.land"], "and the copy's moments are new")
}

// MARK: B4: another movie is never unchanged

private func checkReplacedByAnotherMovie() {
    let before = M.timeline([M.shot()], fx: nil)
    // Deleted and added again: a new clip of the same page at the same place, its movie drawn on another system.
    let replaced = M.receipt(before, M.timeline([M.shot("N", movie: "m2", environment: "4|26A|622")], fx: nil))
    checkEqual(replaced.unchanged.runs, 0, "a new clip that plays another movie of the page is not unchanged")
    checkEqual(replaced.moments?.drawnAgain.map(\.shot), ["N"], "it was drawn again")
    // The same movie under a new id: unchanged.
    let same = M.receipt(before, M.timeline([M.shot("N")], fx: nil))
    checkEqual(same.unchanged.runs, 1, "a new clip that plays the very movie is unchanged")
    // Split, and the right piece drawn again: the run reads as one page still, and part of it is another movie's frames.
    let half = M.receipt(before, M.timeline([M.shot(end: 2), M.shot("S2", movie: "m2", start: 2, end: 6, source: 1)], fx: nil))
    checkEqual(half.moments?.drawnAgain.map(\.shot), ["S2"], "the piece drawn again is told")
    checkEqual(half.unchanged.runs, 0, "and the run isn't unchanged")
    // That split undone by the piece that kept the first movie: the seconds the other movie showed are drawn again.
    let mixed = M.timeline([M.shot(end: 2), M.shot("S2", movie: "m2", start: 2, end: 6, source: 1)], fx: nil)
    let joined = M.receipt(mixed, before)
    checkEqual(joined.moments?.drawnAgain.map(\.shot), ["S"], "a join over another movie's piece draws its seconds again")
    checkEqual(joined.unchanged.runs, 0, "not unchanged either")
    // A movie nobody recorded the key of, then one with a key: not claimed drawn again, and not unchanged either.
    let unrecorded = M.receipt(M.timeline([M.shot(movie: nil)], fx: nil), before)
    check(unrecorded.moments == nil && unrecorded.unchanged.runs == 0, "an unknown movie isn't called the same one")
    // A copy of a shot drawn with a simpler method: told when it was drawn, no news in a copy.
    let simpler = SnapshotMethod(used: "2d", wanted: "webgpu")
    let copied = M.receipt(M.timeline([M.shot(method: simpler)], fx: nil),
                           M.timeline([M.shot(method: simpler), M.shot("C", start: 10, end: 15, method: simpler)], fx: nil))
    check(copied.moments?.steppedDown.isEmpty ?? false, "a copy of a simpler drawing is no news: \(String(describing: copied.moments?.steppedDown))")
    // Why: only what both records say. A movie from before methods were recorded doesn't say it was drawn with another one.
    let method = SnapshotMethod(used: "2d", wanted: "2d")
    checkEqual(M.receipt(before, M.timeline([M.shot(movie: "m2", method: method)], fx: nil)).moments?.drawnAgain.map(\.why), [.other],
               "an unknown method isn't another method")
    checkEqual(M.receipt(M.timeline([M.shot(environment: "")], fx: nil), M.timeline([M.shot(movie: "m2")], fx: nil)).moments?.drawnAgain.map(\.why),
               [.other], "nor is an unknown environment another one")
}

// MARK: B10: followed is measured

private func checkFollowedIsMeasured() {
    let long = SnapshotItem(kind: .text, id: "T", start: 3, end: 8, settings: "t")
    // "land" moves 3 → 4 s with Linkage off, and the still title is tied again where it is: its second at the moment is another one.
    let before = M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", anchor: 3, start: 3, end: 8)], items: [long])
    let retied = M.receipt(before, M.timeline([M.shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 3)])], fx: nil,
                                             ties: [M.tie("T", kind: "text", anchor: 4, start: 3, end: 8)], items: [long]))
    check(retied.moments?.followed.isEmpty ?? true, "a still item tied again followed nothing: \(String(describing: retied.moments?.followed))")
    checkEqual(ties(retied), ["T changed S.land"], "its tie names another second of it: changed")
    // A line and its translation: the line followed; the translation made this round and one retimed on its own didn't.
    let line = SnapshotCue(id: "L", start: 3, end: 4, text: "it lands"), own = SnapshotCue(id: "Lt", start: 3, end: 4, text: "aterriza", track: .translation)
    var moved = line, retimed = own
    (moved.start, moved.end, retimed.start, retimed.end) = (2.5, 3.5, 2.2, 3.2)
    let fresh = SnapshotCue(id: "Lf", start: 2.5, end: 3.5, text: "atterrit", track: .translation)
    let followers = [SnapshotFollower(id: "Lt", kind: "translation"), SnapshotFollower(id: "Lf", kind: "translation")]
    let followed = M.receipt(
        M.timeline([M.shot()], fx: nil, ties: [M.tie("L", kind: "subtitle", anchor: 3, start: 3, end: 4, followers: [followers[0]])], subtitles: [line, own]),
        M.timeline([M.shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], fx: nil,
                   ties: [M.tie("L", kind: "subtitle", anchor: 2.5, start: 2.5, end: 3.5, followers: followers)], subtitles: [moved, retimed, fresh]))
    checkEqual(followed.moments?.followed.map(\.item), ["L"], "only what was there and moved as much followed")
}

// MARK: B6: gone means nowhere

private func checkGoneIsGone() {
    // A picture on V2 tied to "land", dragged down to V1 (its tie goes: V1 clips aren't tied), where it still starts on the moment.
    func scene(_ lane: String, at start: Double, tied: Bool) -> EditSnapshot {
        let picture = Fixture.piece("P", "photo", start, start + 2, source: 0)
        var snapshot = M.timeline([M.shot()], fx: nil, ties: tied ? [M.tie("P", anchor: start, start: start, end: start + 2)] : [],
                                  v1: lane == "main" ? [picture] : [])
        if lane != "main" { snapshot.tracks.append(Fixture.picture([picture], lane: lane, name: "V3")) }
        return snapshot
    }
    let still = M.receipt(scene("v3", at: 3, tied: true), scene("main", at: 3, tied: false))
    check(still.moments?.nearMoment.isEmpty ?? true, "a picture moved to V1 is not gone, and it still sits on the moment: \(String(describing: still.moments?.nearMoment))")
    let later = M.receipt(scene("v3", at: 3, tied: true), scene("main", at: 5, tied: false))
    checkEqual(later.moments?.nearMoment.map { "\($0.item) \($0.gone == true)" }, ["P false"], "put elsewhere on V1: off the moment, not gone")
    let deleted = M.receipt(scene("v3", at: 3, tied: true), M.timeline([M.shot()], fx: nil))
    checkEqual(deleted.moments?.nearMoment.map { "\($0.item) \($0.gone == true)" }, ["P true"], "deleted: gone")
    // A sound no track holds (muted, or on a hidden lane) is on the timeline all the same: tied, untied, left off, never gone.
    func muted(_ at: Double, tied: Bool) -> EditSnapshot {
        var snapshot = M.timeline([M.shot()], fx: nil, ties: tied ? [M.tie("fx", anchor: at, start: at, end: at + 0.5)] : [])
        snapshot.silent = [SnapshotPlace(id: "fx", asset: "boom", start: at, end: at + 0.5, sourceStart: 0)]
        return snapshot
    }
    let untied = M.receipt(M.timeline([M.shot()], ties: [M.tie(anchor: 3, start: 3, end: 3.5)]), muted(3, tied: false))
    check(untied.moments?.nearMoment.isEmpty ?? false, "muted and untied where it sat: not gone: \(String(describing: untied.moments?.nearMoment))")
    checkEqual(ties(untied), ["fx removed S.land"], "its tie went")
    checkEqual(ties(M.receipt(muted(3, tied: false), muted(3, tied: true))), ["fx made S.land"], "a tie on a muted sound is told")
    checkEqual(M.receipt(muted(3, tied: true), muted(3.5, tied: false)).moments?.nearMoment.map { "\($0.item) \($0.gone == true)" }, ["fx false"],
               "moved off it while muted: off it, not gone")
}

// MARK: B7: half a frame, before and after each on its own

private func checkOnAndOffEachSide() {
    // An untied line 12 ms early, then 12 ms late: on the moment both times (half a frame at 30 fps is 16.7 ms).
    func lined(_ start: Double) -> EditSnapshot {
        M.timeline([M.shot()], fx: nil, subtitles: [SnapshotCue(id: "L", start: start, end: start + 1, text: "it lands")])
    }
    check(M.receipt(lined(2.988), lined(3.012)).moments?.nearMoment.isEmpty ?? true, "moved inside half a frame of the moment: still on it")
    checkEqual(M.receipt(lined(3.012), lined(3.024)).moments?.nearMoment.map(\.item), ["L"], "12 ms late, then 24: off it now")
    // A tied title 12 ms late, then 24 ms late: it left its moment this round.
    func tied(_ late: Double) -> EditSnapshot {
        M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", anchor: 3 + late, start: 3 + late, end: 4 + late)],
                   items: [SnapshotItem(kind: .text, id: "T", start: 3 + late, end: 4 + late, settings: "t")])
    }
    checkEqual(M.receipt(tied(0.012), tied(0.024)).moments?.offMoment.map(\.item), ["T"], "a tied item that crosses half a frame is off its moment")
    check(M.receipt(tied(0.024), tied(0.03)).moments?.offMoment.isEmpty ?? true, "one already off it by about as much is not told again")
    // Tied half a second after "land", then untied where it stands: where its tie put it, so no longer tied and not off it.
    let after = SnapshotItem(kind: .text, id: "T", start: 3.5, end: 4.5, settings: "t")
    let untied = M.receipt(M.timeline([M.shot()], fx: nil, ties: [M.tie("T", kind: "text", offset: 0.5, anchor: 3.5, start: 3.5, end: 4.5)], items: [after]),
                           M.timeline([M.shot()], fx: nil, items: [after]))
    check(untied.moments?.nearMoment.isEmpty ?? false && ties(untied) == ["T removed S.land"],
          "an item tied at a distance from its moment keeps that distance: \(String(describing: untied.moments))")
}

// MARK: The sweep: a V1 cut whose clip was split, the page's hit

private func checkCutAfterASplit() {
    // V1's cut at 3 s sat on "land"; the round splits its left clip and the re-render moves "land" to 2.5 s: the cut is still there, off it.
    func cut(_ left: [SnapshotPiece], land: Double) -> EditSnapshot {
        M.timeline([M.shot(page: land == 2 ? "glass" : "amber", movie: land == 2 ? "m1" : "m2", moments: [("crack", 0.5), ("land", land)])], fx: nil,
                   v1: left + [Fixture.piece("b", "B", 3, 8, source: 0)])
    }
    let whole = cut([Fixture.piece("a", "A", 0, 3, source: 0)], land: 2)
    let split = [Fixture.piece("a", "A", 0, 1, source: 0), Fixture.piece("a2", "A", 1, 3, source: 1)]
    checkEqual(M.receipt(whole, cut(split, land: 1.5)).moments?.nearMoment.map(\.item), ["a|b"], "a cut whose clip was split is still that cut")
    check(M.receipt(whole, cut(split, land: 2)).moments == nil, "and on its moment when nothing moved")
}

private func checkHit() {
    // The page's hit at 2.2 s (3.2 s on the timeline), never in its list: an effect tied to it, a title that sits on it.
    let on = SnapshotItem(kind: .text, id: "T", start: 3.2, end: 4, settings: "t")
    func scene(hit: Double, fx: Double, linkage: Bool) -> EditSnapshot {
        M.timeline([M.shot(page: "glass\(hit)", movie: "m\(hit)", hit: hit)], fx: fx,
                   ties: [M.tie(moment: "hit", anchor: fx, start: fx, end: fx + 0.5)], items: [on], linkage: linkage)
    }
    let followed = M.receipt(scene(hit: 2.2, fx: 3.2, linkage: true), scene(hit: 1.7, fx: 2.7, linkage: true))
    checkEqual(followed.moments?.followed, [FollowedItem(item: "fx", kind: "clip", moment: "hit", shift: -0.5)], "what is tied to the hit followed it")
    check(followed.moments?.moved.isEmpty ?? false, "the hit is no moment of the page's list: \(String(describing: followed.moments?.moved))")
    checkEqual(followed.moments?.nearMoment.map { "\($0.item) \($0.moment)" }, ["T hit"], "what sat on it and stayed is no longer on it")
    let left = M.receipt(scene(hit: 2.2, fx: 3.2, linkage: true), scene(hit: 1.7, fx: 3.2, linkage: false))
    checkEqual(left.moments?.offMoment.map { "\($0.item) \($0.moment) \($0.why ?? "")" }, ["fx hit linkage_off"], "left behind: off it, and why")
}
