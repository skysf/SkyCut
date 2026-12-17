import Foundation
import SrtFlowShared

// Snapshot, runs and in-order matching (docs/plans/2026-12-17-edit-receipt.md 4.1, 4.2): a split that changes nothing is no
// change and one that adds a fade at the join is; a ripple delete leaves the rest unchanged and moved; two runs swapped are a
// change; a trim is a change of that clip; a gap is an edited span; a neighbour's transition changes a run "by its neighbour";
// a run moved to another lane is moved, not removed and added; a relink is no change.

func runRunChecks() {
    checkSplits()
    checkRippleDelete()
    checkSwapAndTrim()
    checkGapsAndNeighbours()
    checkLanesAndRelink()
    checkItems()
}

private func checkSplits() {
    let before = Fixture.snapshot(Fixture.talkingHead([("x", "A", 0, 10, 0)]))
    let split = Fixture.snapshot(Fixture.talkingHead([("x", "A", 0, 4, 0), ("y", "A", 4, 10, 4)]))
    let diff = Fixture.diff(before, split)
    for track in diff.tracks {
        checkEqual(track.after.count, 1, "\(track.track): a split that changes nothing joins back into one run")
        checkEqual(track.unchanged.count, 1, "\(track.track): the run is unchanged")
        check(track.spans.isEmpty && track.changed.isEmpty && track.added.isEmpty, "\(track.track): no span, nothing changed or added")
    }
    check(diff.output.isEmpty && diff.items.isEmpty, "a no-op split changes no output property or item")

    var faded = split
    faded.tracks[1].pieces[0].tail = SnapshotEdge(fade: 0.5)
    let fadedDiff = Fixture.diff(before, faded)
    let sound = fadedDiff.track("sound:main")!
    checkEqual(sound.after.count, 2, "a fade at the join keeps the two halves apart")
    checkEqual(sound.unchanged.count, 0, "the run with a new fade at its join is not unchanged")
    checkEqual(sound.changed.count, 1, "the left half is the same clip, changed")
    checkEqual(sound.added, [1], "the right half is new")
    checkEqual(sound.spans.count, 1, "one edited span")
    checkEqual(fadedDiff.track("picture:main")!.unchanged.count, 1, "the picture is untouched by a sound fade")

    // A link group split into two pairs (LinkRegrouping): the relation (a picture with one sound) stays, so it still joins.
    let linked = Fixture.snapshot([
        Fixture.picture([Fixture.piece("x", "A", 0, 10, source: 0, link: "g")]),
        Fixture.sound([Fixture.piece("s", "A", 0, 10, source: 0, link: "g", audioOnly: true)], lane: "a1", name: "A1")
    ])
    let linkedSplit = Fixture.snapshot([
        Fixture.picture([Fixture.piece("x", "A", 0, 4, source: 0, link: "g"), Fixture.piece("y", "A", 4, 10, source: 4, link: "h")]),
        Fixture.sound([Fixture.piece("s", "A", 0, 4, source: 0, link: "g", audioOnly: true),
                                         Fixture.piece("t", "A", 4, 10, source: 4, link: "h", audioOnly: true)], lane: "a1", name: "A1")
    ])
    let linkedDiff = Fixture.diff(linked, linkedSplit)
    check(linkedDiff.tracks.allSatisfy { $0.unchanged.count == 1 && $0.spans.isEmpty },
          "a linked pair split into two pairs (new group ids) is no change")
    var unlinked = linked
    unlinked.tracks[1].pieces[0].link = nil
    unlinked.tracks[0].pieces[0].link = nil
    check(Fixture.diff(linked, unlinked).tracks.allSatisfy { $0.unchanged.isEmpty }, "unlinking a pair changes both runs' relations")
}

private func checkRippleDelete() {
    let before = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "A", 5, 10, 20), ("c", "A", 10, 15, 40)]))
    let after = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("c", "A", 5, 10, 40)]))
    let diff = Fixture.diff(before, after)
    let sound = diff.track("sound:main")!
    checkEqual(sound.unchanged.count, 2, "the clips around a ripple delete are unchanged")
    checkEqual(sound.removed, [1], "the deleted clip is removed")
    checkEqual(sound.moved(epsilon: 0.0005).count, 1, "the clip after it moved earlier: moved, not changed")
    checkEqual(sound.spans.count, 1, "one edited span where it was")
    checkClose(sound.spans.first?.before.start, 5, "the span starts where the clip was")
    checkClose(sound.spans.first?.before.end, 10, "and ends where it ended")
    checkClose(sound.spans.first?.after.start, 5, "after the delete it is a point at 5 s")
    checkClose(sound.spans.first?.after.end, 5, "zero long")
    check(diff.output.contains { $0.what == "length" && $0.before == "15.000" && $0.after == "10.000" }, "the film got 5 s shorter")

    // Without a ripple, the deleted clip's place stays its own time (a gap is left there).
    let gapLeft = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("c", "A", 10, 15, 40)]))
    let left = Fixture.diff(before, gapLeft).track("sound:main")!
    checkClose(left.spans.first?.after.start, 5, "a delete without a ripple: the span after is where the clip was")
    checkClose(left.spans.first?.after.end, 10, "for as long as it was")
    let lastGone = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "A", 5, 10, 20)]))
    let last = Fixture.diff(before, lastGone).track("sound:main")!
    checkClose(last.spans.first?.after.start, 10, "the last clip deleted: the span after is still where it was")
    checkClose(last.spans.first?.after.end, 15, "not a point where the track now ends")
}

private func checkSwapAndTrim() {
    let before = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "A", 5, 10, 20)]))
    let swapped = Fixture.snapshot(Fixture.talkingHead([("b", "A", 0, 5, 20), ("a", "A", 5, 10, 0)]))
    let swap = Fixture.diff(before, swapped).track("sound:main")!
    checkEqual(swap.unchanged.count, 1, "two runs swapped: one stays in order")
    checkEqual(swap.reordered.count, 1, "the other is reordered (same content, out of order)")
    check(swap.removed.isEmpty && swap.added.isEmpty && swap.changed.isEmpty, "nothing removed, added or changed by a swap")
    check(!swap.spans.isEmpty, "a swap is an edited span")

    let trimmed = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 4, 0), ("b", "A", 4, 9, 20)]))
    let trim = Fixture.diff(before, trimmed).track("sound:main")!
    checkEqual(trim.changed.map(\.before), [0], "a trimmed clip is changed")
    check(trim.changed.first?.byNeighbour == false, "a trim is the clip's own change")
    checkEqual(trim.unchanged.count, 1, "the clip after it is unchanged (moved)")

    var settings = before
    settings.tracks[1].pieces[1].settings = "volume 0.5"
    let changed = Fixture.diff(before, settings).track("sound:main")!
    checkEqual(changed.changed.map(\.after), [1], "a clip with new settings is changed")
}

private func checkGapsAndNeighbours() {
    let before = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "B", 5, 10, 0)]))
    let gap = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "B", 6, 11, 0)]))
    let sound = Fixture.diff(before, gap).track("sound:main")!
    checkEqual(sound.unchanged.count, 2, "a clip moved 1 s later is unchanged in content")
    checkEqual(sound.spans.count, 1, "the gap that opened is an edited span")
    checkClose(sound.spans.first?.gapChange, 1, "the gap grew by 1 s")
    checkEqual(sound.moved(epsilon: 0.0005).count, 1, "the clip is moved")

    // A neighbour's transition widened what renders of "b" (its own window stayed 0…5).
    let edge = SnapshotEdge(transition: 0.5)
    let plain = Fixture.snapshot([Fixture.sound([
        Fixture.piece("a", "A", 0, 5, source: 0, own: SourceSpan(start: 0, end: 5)),
        Fixture.piece("b", "B", 5, 10, source: 0, own: SourceSpan(start: 0, end: 5))
    ])])
    let crossed = Fixture.snapshot([Fixture.sound([
        Fixture.piece("a", "A", 0, 5.25, source: 0, tail: edge, own: SourceSpan(start: 0, end: 5)),
        Fixture.piece("b", "B", 4.75, 10, source: -0.25, head: edge, own: SourceSpan(start: 0, end: 5))
    ])])
    let neighbour = Fixture.diff(plain, crossed).track("sound:main")!
    checkEqual(neighbour.changed.count, 2, "a new transition changes what renders of both clips")
    check(neighbour.changed.allSatisfy(\.byNeighbour), "with their own windows unchanged: changed by the neighbour's transition")
}

private func checkLanesAndRelink() {
    let before = Fixture.snapshot([
        Fixture.sound([Fixture.piece("m", "M", 0, 30, source: 0, audioOnly: true)], lane: "a1", name: "A1"),
        Fixture.sound([], lane: "a2", name: "A2")
    ])
    let after = Fixture.snapshot([
        Fixture.sound([], lane: "a1", name: "A1"),
        Fixture.sound([Fixture.piece("m", "M", 0, 30, source: 0, audioOnly: true)], lane: "a2", name: "A2")
    ])
    let diff = Fixture.diff(before, after)
    checkEqual(diff.crossMoves.count, 1, "music moved from A1 to A2 unchanged is one move")
    check(diff.tracks.allSatisfy { $0.removed.isEmpty && $0.added.isEmpty }, "not removed and added")

    var relinked = before
    relinked.tracks[0].pieces[0].file = "/Volumes/Other/music.wav"
    let relink = Fixture.diff(before, relinked)
    check(relink.tracks.allSatisfy { $0.spans.isEmpty } && relink.crossMoves.isEmpty, "a relink (same content, new path) is no change")

    let muted = Fixture.snapshot(before.tracks, master: 0)
    check(Fixture.diff(before, muted).output.contains { $0.what == "master_volume" && $0.after == "0" }, "a master mute is an output change")
    // Lanes swapped, named by their new places as the App names them (V2 is whichever lane is second): told by their ids.
    var reordered = Fixture.snapshot(before.tracks)
    reordered.output.lanes.reverse()
    for index in reordered.output.lanes.indices { reordered.output.lanes[index].name = "A\(index + 1)" }
    let order = Fixture.diff(before, reordered).output.first { $0.what == "layer_order" }
    checkEqual(order?.before, "A1,A2", "the order of layers changed: before, by the names the lanes had")
    checkEqual(order?.after, "A2,A1", "after, the same names in their new order")
    let nudged = Fixture.snapshot(before.tracks, master: 1.0004)
    let master = Fixture.diff(before, nudged).output.first { $0.what == "master_volume" }
    check(master != nil && master?.before != master?.after, "the master moved by 0.0004 shows, and reads different: \(String(describing: master))")
    var fader = before
    fader.output.lanes[0].fader = 0.5
    check(Fixture.diff(before, fader).output.contains { $0.what == "fader" && $0.lane == "A1" }, "a lane's fader is an output change")
    let louder = Fixture.diff(before, fader)
    check(louder.tracks.allSatisfy { $0.spans.isEmpty }, "a fader change is not every run on the lane changed")
}

private func checkItems() {
    let tracks = Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "A", 5, 10, 20), ("c", "A", 10, 15, 40)])
    let title = SnapshotItem(kind: .text, id: "t", start: 11, end: 13, settings: "Title")
    let cue = SnapshotCue(id: "q", start: 12, end: 14, text: "hello there")
    let before = Fixture.snapshot(tracks, items: [title], subtitles: [cue])
    var after = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("c", "A", 5, 10, 40)]),
                                 items: [SnapshotItem(kind: .text, id: "t", start: 6, end: 8, settings: "Title")],
                                 subtitles: [SnapshotCue(id: "q", start: 7, end: 9, text: "hello there")])
    check(Fixture.diff(before, after).items.isEmpty, "a title and a cue that moved with V1's picture are no change")
    after.items[0].start = 6.5
    after.items[0].end = 8.5
    checkEqual(Fixture.diff(before, after).items.map { $0.kind }, [ItemChange.Kind.retimed], "a title moved apart from its picture is retimed")
    after.subtitles[0].text = "hello"
    check(Fixture.diff(before, after).items.contains { $0.item == "subtitle" && $0.kind == .changed }, "a cue with new text is changed")
    after.items = []
    check(Fixture.diff(before, after).items.contains { $0.item == "text" && $0.kind == .removed }, "a deleted title is removed")
}
