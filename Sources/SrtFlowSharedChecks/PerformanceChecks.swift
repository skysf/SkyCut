import Foundation
import SrtFlowShared

// Time per round may not get slower (docs/plans/2026-12-17-edit-receipt.md section 10): a receipt for a synthetic two-hour
// timeline (2,000 segments: 1,000 talking-head clips with their own sound; 20,000 words; 200 cut sides from 100 sentences
// deleted with a ripple) must finish within a generous budget. It catches complexity mistakes (a quadratic match, a word
// scan per run) without a wall-clock ratchet that flakes: the budget is 1 s on a CI runner, and this debug build of the
// checks runs slower than the App's optimized one.

func runPerformanceChecks() {
    let clips = 1_000, assets = 10, clipSeconds = 7.2
    // Each asset is a 720 s take; clip i plays its own 7.2 s of take i % 10.
    func pieces(keeping keep: (Int) -> Bool) -> [(String, String, Double, Double, Double)] {
        var cursor = 0.0
        return (0..<clips).filter(keep).map { index in
            defer { cursor += clipSeconds }
            return ("clip\(index)", "take\(index % assets)", cursor, cursor + clipSeconds, Double(index / assets) * clipSeconds)
        }
    }
    let before = Fixture.snapshot(Fixture.talkingHead(pieces { _ in true }))
    let after = Fixture.snapshot(Fixture.talkingHead(pieces { $0 % 10 != 5 }))
    // 2,000 words per take: one every 0.36 s.
    var assetWords: [String: AssetWords] = [:]
    for asset in 0..<assets {
        let words = (0..<2_000).map { IndexWord(text: "t\(asset)w\($0)", start: Double($0) * 0.36, end: Double($0) * 0.36 + 0.3) }
        assetWords["take\(asset)"] = AssetWords(covered: [SourceSpan(start: 0, end: 720)], words: words)
    }
    let words = WordRevision(revision: "perf", assets: assetWords)
    checkEqual(before.tracks.reduce(0) { $0 + $1.pieces.count }, 2_000, "the two-hour timeline has 2,000 segments")

    let started = Date()
    let diff = EditDiff.make(before: before, after: after, tolerances: Fixture.tolerances)
    let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
        var judged = cut
        judged.outgoing?.verdict = CutVerdict(kind: .inPause)
        judged.incoming?.verdict = CutVerdict(kind: .onSpeech)
        judged.outgoing?.levelDB = -50
        judged.incoming?.levelDB = -20
        return judged
    }
    let receipt = EditReceipt.make(diff: diff, cuts: cuts, words: words)
    let json = try? receipt.json()
    let seconds = Date().timeIntervalSince(started)

    checkEqual(cuts.reduce(0) { $0 + $1.sides.count }, 200, "100 deleted sentences make 200 cut sides")
    checkEqual(receipt.words.lost.reduce(0) { $0 + $1.words }, 100 * 20, "every deleted sentence loses its 20 words")
    check(json != nil, "the receipt encodes")
    print("Two-hour receipt: \(String(format: "%.3f", seconds)) s (2,000 segments, 20,000 words, 200 cut sides)")
    check(seconds < 1, "a two-hour receipt takes \(String(format: "%.3f", seconds)) s; the budget is 1 s")
}
