import Foundation
import SrtFlowShared

// Words (docs/plans/2026-12-17-edit-receipt.md 4.4): heard by raw midpoint, counted per playback (one of two repeats deleted
// loses its words once, at its own times), grouped into passages; a sentence deleted, a retake added, a trim that cuts the
// last words; a swap loses and adds nothing; a muted master loses everything heard; heard spans without words are unknown,
// as file and source range, removed material included.

/// A take of ten words, one a second from 0 s ("w0" … "w9"), each 0.6 s long; covered 0…10 s.
private func take(_ asset: String = "T", covered: [SourceSpan] = [SourceSpan(start: 0, end: 10)]) -> WordRevision {
    let words = (0..<10).map { IndexWord(text: "w\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
    return WordRevision(revision: "r1", assets: [asset: AssetWords(covered: covered, words: words)])
}

private func sound(_ pieces: [SnapshotPiece], master: Double = 1) -> EditSnapshot {
    Fixture.snapshot([Fixture.sound(pieces)], master: master)
}

func runWordChecks() {
    checkLostAndAdded()
    checkRepeats()
    checkUnknown()
    checkEqual(EditWords.joined(["Hello,", "world", "."]), "Hello, world.", "words joined with spaces, none before punctuation")
    checkEqual(EditWords.joined(["我们", "今天", "说", "Swift"]), "我们今天说Swift", "no spaces next to CJK")
}

private func checkLostAndAdded() {
    let words = take()
    // Three sentences: 0–3 s, 3–6 s, 6–10 s of the take; the middle one deleted with a ripple.
    let before = sound([Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
                        Fixture.piece("c", "T", 6, 10, source: 6, settings: "c")])
    let after = sound([Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")])
    let deleted = EditWords.changes(Fixture.diff(before, after), words: words)
    checkEqual(deleted.lost.map(\.text), ["w3 w4 w5"], "a deleted sentence loses its three words, as one passage")
    checkClose(deleted.lost.first?.at.start, 3.2, "the passage's time before the round")
    checkEqual(deleted.lost.first?.words, 3, "three words")
    check(deleted.added.isEmpty, "nothing added by a delete")

    let trimmed = sound([Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
                         Fixture.piece("c", "T", 6, 8.3, source: 6, settings: "c")])
    checkEqual(EditWords.changes(Fixture.diff(before, trimmed), words: words).lost.map(\.text), ["w8 w9"],
               "a trim at 8.3 s loses the words whose midpoint is past it")

    let retake = sound([Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
                        Fixture.piece("c", "T", 6, 10, source: 6, settings: "c"), Fixture.piece("r", "T", 10, 12, source: 1, settings: "r")])
    let added = EditWords.changes(Fixture.diff(before, retake), words: words)
    checkEqual(added.added.map(\.text), ["w1 w2"], "a retake moved in adds the words it plays (midpoints 1.5 and 2.5 s inside 1…3)")
    check(added.lost.isEmpty, "and loses none")

    let swapped = sound([Fixture.piece("c", "T", 0, 4, source: 6, settings: "c"), Fixture.piece("b", "T", 4, 7, source: 3, settings: "b"),
                         Fixture.piece("a", "T", 7, 10, source: 0)])
    let swap = EditWords.changes(Fixture.diff(before, swapped), words: words)
    check(swap.lost.isEmpty && swap.added.isEmpty, "a swap loses and adds no word (every word is still heard once)")

    let muted = sound(before.tracks[0].pieces.map { var piece = $0; piece.level = 0; return piece }, master: 0)
    checkEqual(EditWords.changes(Fixture.diff(before, muted), words: words).lost.reduce(0) { $0 + $1.words }, 10,
               "a muted master loses every word heard")
}

private func checkRepeats() {
    let words = take()
    // The same passage (2–5 s of the take) heard twice; the first playback deleted.
    let before = sound([Fixture.piece("a", "T", 0, 3, source: 2), Fixture.piece("b", "T", 3, 6, source: 2, settings: "again")])
    let after = sound([Fixture.piece("b", "T", 0, 3, source: 2, settings: "again")])
    let changes = EditWords.changes(Fixture.diff(before, after), words: words)
    checkEqual(changes.lost.map(\.text), ["w2 w3 w4"], "one of two repeats deleted loses its words once")
    checkClose(changes.lost.first?.at.start, 0.2, "at the deleted playback's own times")

    // The same, both playbacks alike in every setting: the survivor is matched by its clip id, so the loss is the first one's.
    let alike = sound([Fixture.piece("a", "T", 0, 3, source: 2), Fixture.piece("b", "T", 3, 6, source: 2)])
    let kept = sound([Fixture.piece("b", "T", 0, 3, source: 2)])
    let tie = EditWords.changes(Fixture.diff(alike, kept), words: words)
    checkClose(tie.lost.first?.at.start, 0.2, "ties go to the surviving clip: the lost words are the deleted playback's")
    checkEqual(tie.lost.first?.clip, "a", "the deleted clip is named")
    let first = sound([Fixture.piece("a", "T", 0, 3, source: 2)])
    let other = EditWords.changes(Fixture.diff(alike, first), words: words)
    checkClose(other.lost.first?.at.start, 3.2, "the second playback deleted: its own times (the survivor kept its clip id)")
    checkEqual(other.lost.first?.clip, "b", "and its clip")

    // The first playback deleted and the survivor's gain changed (Codex CXRCPT1, S3): the survivor's words cancel against
    // what it lives on in, so the loss is still the deleted one's.
    let louder = sound([Fixture.piece("b", "T", 0, 3, source: 2, settings: "again, louder")])
    let changedSurvivor = EditWords.changes(Fixture.diff(before, louder), words: words)
    checkEqual(changedSurvivor.lost.first?.clip, "a", "a repeat deleted while the other is changed: the loss is the deleted one's")

    // Codex CXRCPT2 F: [A, X, B], A and B alike; A deleted and B moved before X. Matching by content pairs A with B's new
    // place; identity says A is gone: the lost words are A's, at A's times.
    let three = sound([Fixture.piece("a", "T", 0, 3, source: 2), Fixture.piece("x", "X", 3, 6, source: 0, settings: "x"),
                       Fixture.piece("b", "T", 6, 9, source: 2)])
    let moved = sound([Fixture.piece("b", "T", 0, 3, source: 2), Fixture.piece("x", "X", 3, 6, source: 0, settings: "x")])
    let twin = EditWords.changes(Fixture.diff(three, moved), words: words)
    checkEqual(twin.lost.map(\.clip), ["a"], "the deleted twin's words are lost, not the one that moved")
    checkClose(twin.lost.first?.at.start, 0.2, "at its own times")
    check(twin.added.isEmpty, "the twin that moved adds nothing")
    checkClose(changedSurvivor.lost.first?.at.start, 0.2, "at its own times")
    check(changedSurvivor.added.isEmpty, "the changed survivor adds nothing")
}

private func checkUnknown() {
    let partial = take(covered: [SourceSpan(start: 0, end: 4)])
    let before = sound([Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
                        Fixture.piece("c", "T", 6, 10, source: 6, settings: "c")])
    let after = sound([Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")])
    let unknown = EditWords.changes(Fixture.diff(before, after), words: partial).unknown
    checkEqual(unknown.map(\.side), ["before"], "the removed sentence's uncovered part is unknown (removed material included)")
    checkClose(unknown.first?.source.start, 4, "from where the index stops covering")
    checkClose(unknown.first?.source.end, 6, "to the end of the removed sentence")
    checkEqual(unknown.first?.file, "/media/T.mov", "with the file, so transcribe can reach it")

    let none = EditWords.changes(Fixture.diff(before, after), words: .empty)
    check(none.lost.isEmpty, "with no words at all nothing is claimed lost")
    checkEqual(none.unknown.count, 1, "and the removed sentence is unknown (one file, one stretch, merged)")
    checkClose(none.unknown.first?.source.end, 6, "3–6 s of the take")

    // Codex CXRCPT3 H: a changed run 0.05 s longer than its fully indexed 10 s file asks for nothing past the file's end.
    let long = sound([Fixture.piece("a", "T", 0, 10.05, source: 0, mediaEnd: 10)])
    let shorter = sound([Fixture.piece("a", "T", 0, 5, source: 0, mediaEnd: 10)])
    let pastEnd = EditWords.changes(Fixture.diff(long, shorter), words: take()).unknown
    check(pastEnd.isEmpty, "a run past its fully indexed file's end leaves nothing unknown: \(pastEnd.map { [$0.source.start, $0.source.end] })")
}
