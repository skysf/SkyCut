import Foundation

// MARK: - Whether a fix's dry run may be applied (plan section 8, "Dry run")
//
// What it covers: the test every fix passes on its dry run, the whole settled transaction run on a copy (magnet, linkage, shapes,
// track colors) and diffed with the shared snapshot code against the state it starts from. It is refused when it would change
// anything beyond its own span: the whole film (only a cut's ripple may change the length), a text, shape, filter or subtitle,
// a clip's track, more black on V1's picture (a gap opened), or any media other than what the fix itself may change (what an edit touched is
// measured as for a person's edit, EditHandsOff, a cut moved by a clip's in point counting only the seconds its head slipped);
// when anything it touches meets a hands-off range; when a heard word would be lost or added; and, for a picture's sound put
// back in step, when the pair is still not as it was before the round.
// What it doesn't: running the dry run (the App's EditFixDryRun), proposing fixes (EditFixes).

extension EditFixes {
    /// Why the dry run `dryRun` of `proposal` can't be applied, or nil. `allowed`: the media the fix itself changes (per clip, from
    /// the edit before it settled); `clips`: the clips it edits (the fixed clip and the partners that follow it); `handsOff`: what
    /// the person changed by hand; `roundBefore`: the state before the round (a resync is checked against it).
    public static func refusal(_ proposal: FixProposal, dryRun: EditDiff, allowed: [HandsOffRange], clips: Set<String>,
                               words: WordRevision, handsOff: [HandsOffRange], roundBefore: EditSnapshot?) -> String? {
        let epsilon = dryRun.tolerances.epsilon
        let output = dryRun.output.filter { !($0.what == "length" && proposal.fix.kind == .cutIntoPause) }
        if let change = output.first { return "it would change the whole film (\(change.lane.map { "\($0) " } ?? "")\(change.what))" }
        if !dryRun.items.isEmpty { return "it would change a text, shape, filter or subtitle" }
        if !dryRun.crossMoves.isEmpty { return "it would move a clip to another track" }
        if black(in: dryRun.after) > black(in: dryRun.before) + epsilon { return "it would open a gap in the picture (black)" }
        let touched = EditHandsOff.ranges(dryRun, slipping: clips)
        if let beyond = touched.first(where: { range in !allowed.contains { within(range, $0, epsilon: epsilon) } }) {
            let name = URL(fileURLWithPath: beyond.file).lastPathComponent
            return "it would change more than its own span (\(name) "
                + "\(EditReceiptSummary.seconds(beyond.source.start))–\(EditReceiptSummary.seconds(beyond.source.end)) s)"
        }
        if touched.contains(where: { EditHandsOff.meets(handsOff, asset: $0.asset, file: $0.file, span: $0.source, epsilon: epsilon) != nil }) {
            return "it touches what the person changed by hand"
        }
        let heard = EditWords.changes(dryRun, words: words)
        if !heard.lost.isEmpty || !heard.added.isEmpty { return "it would change the words heard" }
        if proposal.fix.kind == .resync {
            guard let roundBefore else { return "SkyCut has no state from before the round to compare the pair with" }
            let pairs = EditPairs.check(EditDiff.make(before: roundBefore, after: dryRun.after, tolerances: dryRun.tolerances))
            if pairs.sync.contains(where: { $0.sound == proposal.fix.clip }) { return "the picture and its sound would still not be in step" }
        }
        return nil
    }

    /// The seconds of V1's picture with nothing shown, from the film's start: gaps between shown pieces by V1's own seam rule.
    static func black(in snapshot: EditSnapshot) -> Double {
        guard let track = snapshot.track("picture:main") else { return 0 }
        var black = 0.0, end = 0.0
        for piece in track.pieces.filter({ $0.level > 0 }).sorted(by: { $0.start < $1.start }) {
            if piece.start > end, !track.seam.isSeam(gap: piece.start - end) || end == 0 { black += piece.start - end }
            end = max(end, piece.end)
        }
        return black
    }

    /// `range` lies inside `allowed`: the same media, its seconds within (ends included).
    static func within(_ range: HandsOffRange, _ allowed: HandsOffRange, epsilon: Double) -> Bool {
        (range.asset == allowed.asset || (!range.file.isEmpty && range.file == allowed.file))
            && range.source.start >= allowed.source.start - epsilon && range.source.end <= allowed.source.end + epsilon
    }
}
