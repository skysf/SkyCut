import Foundation
import SrtFlowShared

// Receipts of projects without code shots, whose JSON is held against what it was before code shots existed (GoldenReceiptChecks): the
// receipt's moments section, its counts, rows and spots must leave every byte of such a receipt as it was (code-shots plan section 9).
// Three receipts with something in every part of the JSON: a talking head cut inside a word, a subtitle that no longer matches, a
// retimed title, a fader and an ending; a replaced sound and a pair that can't be told; music moved alone, a voice out of step with its
// picture, a hole on V1, and a clip added at another frame rate over words nobody has.

func goldenReceipts() -> [EditReceipt] { [talkReceipt(), soundReceipt(), moveReceipt()] }

/// Their JSON, one receipt per line.
func goldenJSON() throws -> String {
    try goldenReceipts().map { String(decoding: try $0.json(), as: UTF8.self) }.joined(separator: "\n")
}

/// Another file put in a clip beside a dissolve: the one receipt without code shots meant to read otherwise than in block 1 (its run changed
/// by itself, not by its neighbour's transition: GoldenReceiptChecks says how).
func swappedBesideADissolve() -> EditReceipt {
    let dissolve = SnapshotEdge(transition: 1, kind: "crossFade")
    func film(_ asset: String) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([
            Fixture.piece("a", asset, 0, 5.5, source: 0, tail: dissolve, own: SourceSpan(start: 0, end: 5)),
            Fixture.piece("b", "SEA", 4.5, 9.5, source: 0, head: dissolve, own: SourceSpan(start: 0.5, end: 5))
        ])])
    }
    return EditReceipt.make(diff: Fixture.diff(film("DAWN"), film("DUSK")), cuts: [], words: WordRevision(revision: "golden-swap", assets: [:]))
}

private func talkReceipt() -> EditReceipt {
    let words = WordRevision(revision: "golden-talk", assets: ["TALK": AssetWords(
        covered: [SourceSpan(start: 0, end: 30)],
        words: (0..<30).map { IndexWord(text: "talk\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
    )])
    func film(_ clips: [(String, String, Double, Double, Double)], title: Double, cue: Double, fader: Double, ending: Double) -> EditSnapshot {
        Fixture.snapshot(Fixture.talkingHead(clips), master: 0.9,
                         lanes: [SnapshotLane(lane: "main", name: "V1"), SnapshotLane(lane: "a1", name: "A1", fader: fader)], ending: ending,
                         items: [SnapshotItem(kind: .text, id: "title", start: title, end: title + 2, settings: "title")],
                         subtitles: [SnapshotCue(id: "cue", start: cue, end: cue + 1.6, text: "zebra quartz")])
    }
    let before = film([("a", "TALK", 0, 10, 0), ("b", "TALK", 10, 20, 10)], title: 2, cue: 12.2, fader: 1, ending: 0)
    // Cut inside "talk7", the rest pulled up 5 s; the cue put over words that aren't its own.
    let after = film([("a", "TALK", 0, 7.5, 0), ("b", "TALK", 7.5, 15, 12.5)], title: 2.5, cue: 9.2, fader: 0.5, ending: 16)
    let diff = Fixture.diff(before, after)
    let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
        var judged = cut
        judged.outgoing?.verdict = CutVerdict(kind: .onSpeech, word: "talk7", why: "cuts into a word", suggestedAt: 7.1, suggestedSourceOut: 7.1)
        judged.incoming?.verdict = CutVerdict(kind: .inPause)
        judged.outgoing?.levelDB = -18
        judged.incoming?.levelDB = -62.04
        return judged
    }
    var receipt = EditReceipt.make(diff: diff, cuts: cuts, words: words)
    receipt.setFixes(ReceiptFixes(revision: "p1-r1", ready: [], held: [
        HeldFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 7.5, clip: "a", reason: .wouldStillCut("talk6"))
    ]))
    return receipt
}

private func soundReceipt() -> EditReceipt {
    let pictures = [Fixture.piece("v1", "A", 0, 10, source: 0), Fixture.piece("v2", "B", 10, 20, source: 0)]
    var linked = pictures
    (linked[0].link, linked[1].link) = ("g1", "g2")
    let before = Fixture.snapshot([Fixture.picture(pictures), Fixture.sound(pictures)])
    let after = Fixture.snapshot([
        Fixture.picture(linked), Fixture.sound([]),
        Fixture.sound([Fixture.piece("voice1", "V1VOICE", 0.1, 10, source: 0, link: "g1", audioOnly: true)], lane: "a1", name: "A1"),
        Fixture.sound([Fixture.piece("voice2", "V2VOICE", 10, 20, source: 0, link: "g2", audioOnly: true)], lane: "a2", name: "A2")
    ])
    return EditReceipt.make(diff: Fixture.diff(before, after), cuts: [], words: WordRevision(revision: "golden-sound", assets: [:]))
}

private func moveReceipt() -> EditReceipt {
    func film(_ shots: [SnapshotPiece], voice: Double, music: Double, added: [SnapshotPiece]) -> EditSnapshot {
        Fixture.snapshot([
            Fixture.picture(shots), Fixture.picture(added, lane: "v2", name: "V2"),
            Fixture.sound([Fixture.piece("voice", "VOICE", voice, voice + 5, source: 0, link: "g", audioOnly: true)], lane: "a1", name: "A1"),
            Fixture.sound([Fixture.piece("music", "MUSIC", music, music + 6, source: 0, audioOnly: true, role: "music")], lane: "a2", name: "A2"),
            Fixture.sound(added.map { var piece = $0; piece.isAudioOnly = false; return piece }, lane: "v2", name: "V2")
        ])
    }
    let shots = [Fixture.piece("p0", "P", 0, 4, source: 0), Fixture.piece("p1", "Q", 4, 8, source: 0), Fixture.piece("p2", "R", 8, 16, source: 0, link: "g")]
    let before = film(shots, voice: 8, music: 2, added: [])
    // p1 deleted without a ripple; the voice slid 0.2 s late, the music 0.5 s later; a 25 fps clip on V2.
    let after = film([shots[0], shots[2]], voice: 8.2, music: 2.5, added: [Fixture.piece("new", "CITY", 5, 7, source: 0, frameRate: 25)])
    return EditReceipt.make(diff: Fixture.diff(before, after), cuts: [], words: WordRevision(revision: "golden-move", assets: [:]))
}
