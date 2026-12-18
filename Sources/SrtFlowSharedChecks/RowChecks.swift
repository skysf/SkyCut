import Foundation
import SrtFlowShared

// The person's rows of spots (edit receipt plan section 9; the user's notes, 2026-12-18): every reason's group is where the
// counts count it, every needs-a-look reason comes before every unverified one before every plain one, a row names its spot's
// lead reason and shows that reason's own time, the rows come problems first and then by time, and a click lands a second
// before the time shown, never before the film's start.

func runRowChecks() {
    checkGroups()
    checkGroupsAgreeWithCounts()
    checkLeadAndLanding()
    checkRowOrder()
}

/// One of every kind, with its group.
private let everyKind: [(SpotReason, SpotGroup)] = [
    (.clippedWord("w", maybe: false), .needsLook), (.clippedWord("w", maybe: true), .needsLook),
    (.cut(track: "V1", verdicts: [.onSpeech]), .needsLook), (.cut(track: "V1", verdicts: [.inPause, .onSound]), .needsLook),
    (.cut(track: "V1", verdicts: [.onSpeech, .unverified]), .needsLook), (.clickHint(track: "A1"), .needsLook),
    (.sync(.drift), .needsLook), (.sync(.unlinked), .needsLook), (.replacedSound(.needsLook), .needsLook),
    (.subtitle, .needsLook), (.frameRate(25, project: 30), .needsLook),
    (.cut(track: "V1", verdicts: [.inPause, .unverified]), .unverified), (.sync(.unverified), .unverified),
    (.replacedSound(.unverified), .unverified),
    (.cut(track: "V1", verdicts: [.quietSpot]), .plain), (.cut(track: "V1", verdicts: [.fileEdge, .inPause]), .plain),
    (.moved(track: "A2", sound: true, shift: 0.2), .plain), (.edited(track: "V1", sound: false), .plain),
    (.item("text", .added), .plain)
]

private func checkGroups() {
    for (kind, group) in everyKind { checkEqual(kind.group, group, "\(kind.text)'s group") }
    func priorities(_ group: SpotGroup) -> [Int] { everyKind.filter { $0.1 == group }.map(\.0.priority) }
    check(priorities(.needsLook).max()! < priorities(.unverified).min()! && priorities(.unverified).max()! < priorities(.plain).min()!,
          "every needs-a-look reason comes before every unverified one, before every plain one")
}

/// A spot's kind in a group means the counts count that finding there (the spots are capped, the counts are not).
private func checkGroupsAgreeWithCounts() {
    let take = WordRevision(revision: "rows", assets: ["T": AssetWords(
        covered: [SourceSpan(start: 0, end: 60)],
        words: (0..<60).map { IndexWord(text: "w\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
    )])
    let sentences = Fixture.snapshot([Fixture.sound([
        Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("b", "T", 3, 6, source: 3, settings: "b"),
        Fixture.piece("c", "T", 6, 10, source: 6, settings: "c")
    ])])
    func judged(_ after: [SnapshotPiece], _ verdict: CutVerdict.Kind?) -> EditReceipt {
        let diff = Fixture.diff(sentences, Fixture.snapshot([Fixture.sound(after)]))
        let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
            var judged = cut
            judged.outgoing?.verdict = verdict.map { CutVerdict(kind: $0) }
            judged.incoming?.verdict = verdict.map { CutVerdict(kind: $0) }
            return judged
        }
        return EditReceipt.make(diff: diff, cuts: cuts, words: take)
    }
    let deleted = [Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("c", "T", 3, 7, source: 6, settings: "c")]
    let inWord = [Fixture.piece("a", "T", 0, 3, source: 0), Fixture.piece("c", "T", 3, 6.5, source: 6.5, settings: "c")]
    for (name, receipt) in [("a cut in a word on speech", judged(inWord, .onSpeech)), ("a clean cut", judged(deleted, .inPause)),
                            ("a cut not measured", judged(deleted, nil)), ("a cut in a quiet spot", judged(deleted, .quietSpot))] {
        let groups = Set(receipt.spots.flatMap(\.kinds).map(\.group))
        check(!groups.contains(.needsLook) || receipt.counts.needsLook > 0, "\(name): a needs-a-look row is counted there")
        check(!groups.contains(.unverified) || receipt.counts.unverified > 0, "\(name): an unverified row is counted there")
        check(receipt.counts.needsLook == 0 || groups.contains(.needsLook), "\(name): what is counted to look at has its row")
    }
    checkEqual(judged(inWord, .onSpeech).spotRows.first?.lead?.reason.group, .needsLook, "the word cut leads its spot")
    checkEqual(judged(deleted, nil).spotRows.first?.lead?.reason, .cut(track: "V1", verdicts: [.unverified]),
               "a cut not measured leads the edit around it")
}

private func checkLeadAndLanding() {
    // A merged spot: an edit at 3 s and, inside it, a word cut at 3.5 s. Its row names the word, at 3.5 s, landing at 2.5 s.
    let merged = Spot(from: 2, to: 4.5, reasons: ["V1 picture edited", "clipped word “w3”"],
                      marks: [SpotMark(reason: .edited(track: "V1", sound: false), at: 3),
                              SpotMark(reason: .clippedWord("w3", maybe: false), at: 3.5)])
    checkEqual(merged.lead, SpotMark(reason: .clippedWord("w3", maybe: false), at: 3.5), "a merged spot's row names its word cut")
    checkClose(Fixture.tolerances.landing(before: merged.lead!.at), 2.5, "and a click lands a second before it")
    // Near the start: a change at 0.4 s shows 0.4 s and lands at 0.
    checkClose(Fixture.tolerances.landing(before: 0.4), 0, "a click near the start lands at 0, never before")
    // Two reasons of one priority: the earlier.
    let twice = Spot(from: 0, to: 9, reasons: [], marks: [SpotMark(reason: .edited(track: "V1", sound: false), at: 7),
                                                         SpotMark(reason: .edited(track: "V1", sound: false), at: 2)])
    checkClose(twice.lead?.at, 2, "of two reasons alike the row takes the earlier")
}

private func checkRowOrder() {
    func spot(_ at: Double, _ reason: SpotReason) -> Spot {
        Spot(from: max(0, at - 1), to: at + 1, reasons: [reason.text], marks: [SpotMark(reason: reason, at: at)])
    }
    let spots = [spot(1, .edited(track: "V1", sound: false)), spot(5, .cut(track: "V1", verdicts: [.unverified])),
                 spot(9, .clippedWord("w9", maybe: false)), spot(13, .moved(track: "A2", sound: true, shift: 0.5)),
                 spot(17, .sync(.drift)), spot(21, .sync(.unverified))]
    checkEqual(EditReceipt.rows(of: spots).map { $0.lead!.at }, [9, 17, 5, 21, 1, 13],
               "problems first, then unverified, then plain changes, each by its own time")
    checkEqual(EditReceipt.rows(of: spots).prefix(4).map { $0.lead!.reason.group }, [.needsLook, .needsLook, .unverified, .unverified],
               "the four rows shown are the problems")
    checkEqual(EditReceipt.rows(of: [Spot(from: 5, to: 6, reasons: ["?"]), spots[0]]).map(\.from), [0, 5],
               "a spot without kinds goes after the rest")
}
