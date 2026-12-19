import Foundation
import SrtFlowShared

private typealias M = MomentCase

// The moments section beside the rest of the receipt (Codex CXSHOTS8, 2026-12-19): one round, one story.
// - a tied clip that followed its moment is the same run wherever it went, also past another just like it: no move, no reorder, no edit,
//   no spot, and what stayed between them stayed; its track isn't one with no change at all;
// - one that met another clip there and landed on another track is said to have changed tracks, by its own times, and nothing else is said
//   of anyone (the fresh review's finding);
// - one that stayed, or moved in step with what is around it, holds the others in place as any run does: an untied effect added, dragged or
//   replaced beside it is told, and its twins aren't taken for each other (the fresh review's second and third look);
// - a moment its own piece no longer has is taken out of the page, though the shot's other piece still declares it out of sight;
// - the summary counts what is tied apart from the lines and translations that went along.

func runReceiptMomentRunChecks() {
    checkCrossing()
    checkCrossedAndTheRest()
    checkLandedElsewhere()
    checkHoldsTheRest()
    checkTakenOutOfASplitShot()
    checkTiedAndAlong()
}

/// A shot of 20 s from 0 s with its moments, and clips on A1: (clip, start, the moment it is tied to at its start, its file), 0.3 s each.
private func film(_ clips: [(String, Double, String?, String)], moments: [(String, Double)], page: String) -> EditSnapshot {
    var result = M.timeline([M.shot(page: page, movie: page, start: 0, end: 20, moments: moments)], fx: nil, ties: clips.compactMap { clip in
        clip.2.map { M.tie(clip.0, moment: $0, anchor: clip.1, start: clip.1, end: clip.1 + 0.3) }
    })
    result.tracks.append(Fixture.sound(clips.sorted { $0.1 < $1.1 }.map { Fixture.piece($0.0, $0.3, $0.1, $0.1 + 0.3, source: 0, audioOnly: true) },
                                       lane: "a1", name: "A1"))
    return result
}

/// What the receipt says of A1 besides the moments section: its moves, its run changes and its spots.
private func story(_ receipt: EditReceipt) -> [String] {
    receipt.moves.filter { $0.track == "A1" }.map { "\($0.runs) moved \($0.shift)" }
        + receipt.changes.filter { $0.track == "A1" }.map { "\($0.clip) \($0.kind.rawValue)" }
        + receipt.allSpots.flatMap(\.reasons).filter { $0.hasPrefix("A1") }
}

private func followed(_ receipt: EditReceipt) -> [String] { (receipt.moments?.followed ?? []).map { "\($0.item) \($0.shift)" } }

// MARK: R2

private func checkCrossing() {
    // Rendered again in another order: "a" moves from 3 to 6 s, "b" from 5 to 4; the two ticks go with them, past each other.
    let before = [("a", 3.0), ("b", 5.0)], after = [("a", 6.0), ("b", 4.0)]
    for (files, name) in [(["tick", "tick"], "two alike"), (["boom", "tick"], "two different ones")] {
        let made = M.receipt(film([("x", 3, "a", files[0]), ("y", 5, "b", files[1])], moments: before, page: "one"),
                             film([("y", 4, "b", files[1]), ("x", 6, "a", files[0])], moments: after, page: "two"))
        checkEqual(followed(made), ["x 3.0", "y -1.0"], "\(name): each followed its own moment")
        checkEqual(story(made), [], "\(name): and nothing else is said of them")
        checkEqual(made.unchanged.runs, 2, "\(name): the same two effects, unchanged")
        checkEqual(made.unchanged.moved, 2, "\(name): both somewhere else, explained")
        check(made.words.unknown.isEmpty, "\(name): nothing of them to check: \(made.words.unknown)")
        // Put in again instead, under new ids: the same.
        let again = M.receipt(film([("x", 3, "a", files[0]), ("y", 5, "b", files[1])], moments: before, page: "one"),
                              film([("n", 4, "b", files[1]), ("m", 6, "a", files[0])], moments: after, page: "two"))
        checkEqual(followed(again) + story(again), ["m 3.0", "n -1.0"], "\(name), put in again")
    }
}

private func checkCrossedAndTheRest() {
    let before = [("a", 3.0), ("b", 5.0)], after = [("a", 6.0), ("b", 4.0)]
    // One more of the same file between them, tied to nothing: it stayed, whoever went past it.
    let between = M.receipt(film([("x", 3, "a", "tick"), ("u", 4.5, nil, "tick"), ("y", 5, "b", "tick")], moments: before, page: "one"),
                            film([("y", 4, "b", "tick"), ("u", 4.5, nil, "tick"), ("x", 6, "a", "tick")], moments: after, page: "two"))
    checkEqual(followed(between) + story(between), ["x 3.0", "y -1.0"], "the one that stayed between them stayed")
    checkEqual(between.unchanged.runs, 3, "all three the same")
    check(!between.unchanged.tracks.contains("A1 sound"), "two of them sound at other times: not a track with no change: \(between.unchanged.tracks)")
    // Really moved by as much as one that crossed takes, earlier or later: that is still told, the crossing explains nothing of it.
    for start in [8.7, 9.3] {
        let nudged = M.receipt(film([("x", 3, "a", "tick"), ("y", 5, "b", "tick"), ("u", 9, nil, "boom")], moments: before, page: "one"),
                               film([("y", 4, "b", "tick"), ("x", 6, "a", "tick"), ("u", start, nil, "boom")], moments: after, page: "two"))
        checkEqual(nudged.moves.map(\.clip), ["u"], "what moved on its own after them, to \(start) s, is told: \(story(nudged))")
    }
    // Deleted beside them: told, and only that.
    let deleted = M.receipt(film([("x", 3, "a", "tick"), ("y", 5, "b", "tick"), ("u", 9, nil, "tick")], moments: before, page: "one"),
                            film([("y", 4, "b", "tick"), ("x", 6, "a", "tick")], moments: after, page: "two"))
    checkEqual(deleted.changes.filter { $0.track == "A1" }.map { "\($0.clip) \($0.kind.rawValue)" }, ["u removed"], "what was deleted beside them")
    // One of them louder too: that is its change, wherever it went.
    var louder = film([("y", 4, "b", "tick"), ("x", 6, "a", "tick")], moments: after, page: "two")
    louder.tracks[louder.tracks.count - 1].pieces[1].settings = "louder"
    let changed = M.receipt(film([("x", 3, "a", "tick"), ("y", 5, "b", "tick")], moments: before, page: "one"), louder)
    checkEqual(changed.changes.filter { $0.track == "A1" }.map { "\($0.clip) \($0.kind.rawValue)" }, ["x changed"], "a follower that changed is a change")
    // Two that speak, put in again past each other: no word of theirs was lost or added.
    let heard = WordRevision(revision: "heard", assets: ["one": AssetWords(covered: [SourceSpan(start: 0, end: 1)], words: [IndexWord(text: "left", start: 0.05, end: 0.25)]),
                                                         "two": AssetWords(covered: [SourceSpan(start: 0, end: 1)], words: [IndexWord(text: "right", start: 0.05, end: 0.25)])])
    let spoken = EditReceipt.make(diff: Fixture.diff(film([("x", 3, "a", "one"), ("y", 5, "b", "two")], moments: before, page: "one"),
                                                     film([("n", 4, "b", "two"), ("m", 6, "a", "one")], moments: after, page: "two")), cuts: [], words: heard)
    check(spoken.words.lost.isEmpty && spoken.words.added.isEmpty, "their words went with them: \(spoken.words)")
    // A third that says the same deleted before them: its word is the one lost, not that of the one that crossed.
    let third = EditReceipt.make(diff: Fixture.diff(film([("u", 1, nil, "one"), ("x", 3, "a", "one"), ("y", 5, "b", "one")], moments: before, page: "one"),
                                                    film([("n", 4, "b", "one"), ("m", 6, "a", "one")], moments: after, page: "two")), cuts: [], words: heard)
    checkEqual(third.words.lost.map(\.clip) + third.words.added.map(\.clip), ["u"], "the deleted one's word is the one lost")
    // Not tied: two alike that change places by hand read as the runs are matched, in order (block 1's rule).
    let free = M.receipt(film([("x", 3, nil, "tick"), ("y", 5, nil, "tick")], moments: before, page: "one"),
                         film([("y", 4, nil, "tick"), ("x", 6, nil, "tick")], moments: before, page: "one"))
    checkEqual(story(free).first, "2 moved 1.0", "two alike tied to nothing are matched in order, as before")
}

private func checkLandedElsewhere() {
    // Four items a quarter of a second apart, one effect of 0.4 s on each, so on two tracks. Drawn again in another order on the same beats:
    // every effect follows, meets another, and lands on the first track with room (TimelineLinkageLanding).
    func list(_ a1: [(String, Double, String)], _ a2: [(String, Double, String)], page: String) -> EditSnapshot {
        let all = a1 + a2
        var result = M.timeline([M.shot(page: page, movie: page, start: 0, end: 20, moments: all.map { ($0.2, $0.1) }.sorted { $0.1 < $1.1 })], fx: nil,
                                ties: all.map { M.tie($0.0, moment: $0.2, anchor: $0.1, start: $0.1, end: $0.1 + 0.4) })
        for (name, clips) in [("1", a1), ("2", a2)] {
            result.tracks.append(Fixture.sound(clips.map { Fixture.piece($0.0, "swoosh", $0.1, $0.1 + 0.4, source: 0, audioOnly: true) }, lane: "a\(name)", name: "A\(name)"))
        }
        return result
    }
    let made = M.receipt(list([("t1", 3, "i1"), ("t3", 3.5, "i3")], [("t2", 3.25, "i2"), ("t4", 3.75, "i4")], page: "one"),
                         list([("t3", 3, "i3"), ("t4", 3.5, "i4")], [("t1", 3.25, "i1"), ("t2", 3.75, "i2")], page: "two"))
    checkEqual(followed(made), ["t1 0.25", "t2 0.5", "t3 -0.5", "t4 -0.25"], "each followed its own item")
    checkEqual(made.moves.map { "\($0.clip) \($0.shift)" }, [], "so nothing moved on its own")
    checkEqual(made.changes.filter { $0.track.hasPrefix("A") }.map { "\($0.clip) \($0.kind.rawValue) \($0.track) \($0.before?.start ?? -1) \($0.after?.start ?? -1)" },
               ["t1 moved_lane A1 → A2 3.0 3.25", "t4 moved_lane A2 → A1 3.75 3.5"], "two changed tracks, from where they were to where they are")
    checkEqual(made.unchanged.runs, 2, "the other two are the same")
    // Drawn again twice in one round: "t1" is back at 3 s, on the track it landed on meanwhile, and "t3" took its place there since.
    let back = M.receipt(list([("t1", 3, "i1"), ("t3", 3.5, "i3")], [("t2", 3.25, "i2"), ("t4", 3.75, "i4")], page: "one"),
                         list([("t2", 3.25, "i2"), ("t3", 3.75, "i3")], [("t1", 3, "i1"), ("t4", 3.5, "i4")], page: "three"))
    checkEqual(back.moves.map { "\($0.clip) \($0.shift)" }, [], "one back where it was didn't move")
    checkEqual(back.changes.filter { $0.track.hasPrefix("A") }.map { "\($0.clip) \($0.track) \($0.before?.start ?? -1) \($0.after?.start ?? -1)" },
               ["t1 A1 → A2 3.0 3.0", "t2 A2 → A1 3.25 3.25"], "it changed tracks, and so did the other one that stayed")
}

private func checkHoldsTheRest() {
    // A tick tied to "a" at 6 s between two whooshes tied to nothing; "a" stays, then moves half a second later.
    func whoosh(_ id: String, _ start: Double) -> (String, Double, String?, String) { (id, start, nil, "whoosh") }
    func tick(_ start: Double = 6) -> (String, Double, String?, String) { ("t", start, "a", "tick") }
    func changes(from before: [(String, Double, String?, String)]? = nil, _ after: [(String, Double, String?, String)], to a: Double) -> [String] {
        let made = M.receipt(film(before ?? [whoosh("w1", 4), tick(), whoosh("w2", 9)], moments: [("a", 6)], page: "one"),
                             film(after, moments: [("a", a)], page: a == 6 ? "one" : "two"))
        return made.moves.map { "\($0.clip) moved \($0.shift)" } + made.changes.filter { $0.track == "A1" }
            .map { "\($0.clip) \($0.kind.rawValue) \($0.before?.start ?? -1) \($0.after?.start ?? -1)" }
    }
    for (a, name) in [(6.0, "it stayed"), (6.5, "it moved with its moment")] {
        checkEqual(changes([whoosh("n", 1), whoosh("w1", 4), tick(a), whoosh("w2", 9)], to: a), ["n added -1.0 1.0"], "\(name): a third one added before them, only that")
        checkEqual(changes([tick(a), whoosh("w2", 9), whoosh("w1", 12)], to: a), ["w1 reordered 4.0 12.0"], "\(name): one dragged past it and its twin, only that one")
        // Deleted here and put in there, two alike read as one moved (runs are matched by what they play); the twin after the tied one is itself.
        checkEqual(changes([whoosh("n", 1), tick(a), whoosh("w2", 9)], to: a), ["n moved -3.0"], "\(name): one deleted and another added, nothing of the twin")
    }
    // The same with effects of the tied one's own file: the tie says which of them is the tied one, and it stayed.
    checkEqual(changes(from: [("u", 2, nil, "tick"), tick()], [tick(), ("n", 9, nil, "tick")], to: 6), ["n reordered 2.0 9.0"], "the tied one is itself among its twins")
}

// MARK: R3

private func checkTakenOutOfASplitShot() {
    // A 4 s shot cut at 2 s, "land" at 3 s, in its right piece. That piece drawn again without it.
    let land = [("land", 3.0)]
    let left = M.shot(start: 0, end: 2, moments: land)
    func right(_ page: String, _ moments: [(String, Double)]?, end: Double = 4) -> SnapshotShot {
        M.shot("S2", page: page, movie: page, start: 2, end: end, source: 2, moments: moments)
    }
    let split = M.timeline([left, right("glass", land)], fx: nil), without = M.timeline([left, right("amber", [])], fx: nil)
    func said(_ receipt: EditReceipt) -> [String] {
        (receipt.moments?.gone ?? []).map { "\($0.shot).\($0.moment) gone" } + (receipt.moments?.notShown ?? []).map { "\($0.shot).\($0.moment) trimmed" }
    }
    checkEqual(said(M.receipt(split, without)), ["S2.land gone"], "its own piece has it no more: gone, though the other one still names it")
    // Cut and drawn again in one round: the piece that would show it has it no more.
    checkEqual(said(M.receipt(M.timeline([M.shot(start: 0, end: 4, moments: land)], fx: nil), without)), ["S.land gone"], "also when the same round cut it")
    // Drawn again without it and trimmed before where it was: still its own piece that has it no more.
    checkEqual(said(M.receipt(split, M.timeline([left, right("amber", [], end: 2.8)], fx: nil))), ["S2.land gone"], "also when it is shorter now")
    // Trimmed out of its piece, its page still has it; and deleted with its piece: the shot has it out of sight.
    checkEqual(said(M.receipt(split, M.timeline([left, right("glass", land, end: 2.8)], fx: nil))), ["S2.land trimmed"], "trimmed out of its piece")
    checkEqual(said(M.receipt(split, M.timeline([left], fx: nil))), ["S.land trimmed"], "its piece deleted: the rest of the shot doesn't show it")
    // Its piece's moments unknown now: nothing proves it is gone.
    checkEqual(said(M.receipt(split, M.timeline([left, right("amber", nil)], fx: nil))).filter { $0.hasSuffix("gone") }, [], "unknown is never gone")
}

// MARK: R4

private func checkTiedAndAlong() {
    // A tied narration with two lines of its own and their translation; "land" moves from 3 to 2.5 s and all of it goes along.
    func side(_ start: Double, _ land: Double, page: String) -> EditSnapshot {
        let lines = [SnapshotCue(id: "L1", start: start, end: start + 0.5, text: "it lands"), SnapshotCue(id: "L2", start: start + 0.5, end: start + 1, text: "softly"),
                     SnapshotCue(id: "T", start: start, end: start + 1, text: "aterriza", track: .translation)]
        let along = [SnapshotFollower(id: "L1", kind: "subtitle"), SnapshotFollower(id: "L2", kind: "subtitle"), SnapshotFollower(id: "T", kind: "translation")]
        return M.timeline([M.shot(page: page, movie: page, moments: [("land", land)])], fx: start, ties: [M.tie(anchor: start, start: start, end: start + 0.5, followers: along)],
                          subtitles: lines)
    }
    let made = M.receipt(side(3, 2, page: "one"), side(2.5, 1.5, page: "two"))
    checkEqual(made.moments?.followed.count, 4, "the effect, its lines and their translation")
    check(made.summary.contains("1 tied item(s) moved with their moment, 3 subtitle line(s) with them"), "one is tied, three went along: \(made.summary)")
    let list = (M.json(made)["moments"] as? [String: Any])?["followed"] as? [[String: Any]] ?? []
    checkEqual(Set(list.map { "\($0["item"] ?? "") \($0["with"] ?? "-")" }), ["fx -", "L1 fx", "L2 fx", "T fx"], "each names the tied item it went with")
    // Nothing went along: nothing said of it.
    let alone = M.receipt(M.timeline([M.shot(moments: [("land", 2)])], ties: [M.tie(anchor: 3, start: 3, end: 3.5)]),
                          M.timeline([M.shot(page: "two", movie: "two", moments: [("land", 1.5)])], fx: 2.5, ties: [M.tie(anchor: 2.5, start: 2.5, end: 3)]))
    check(alone.summary.contains("1 tied item(s) moved with their moment") && !alone.summary.contains("with them"), "one tied effect alone: \(alone.summary)")
}
