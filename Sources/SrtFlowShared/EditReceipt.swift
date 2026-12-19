import Foundation

// MARK: - The receipt: what one round changed, and what it may claim (docs/plans/2026-12-17-edit-receipt.md sections 3, 4.7)
//
// What it covers: assembling the receipt from two snapshots, one frozen word revision and the judged cuts: output changes,
// words lost / added / clipped / unknown, cuts with their verdicts and click hints, picture-sound pairs that drifted, replaced
// sound, subtitles that no longer match, added material whose frame rate doesn't fit, every run change with its times, runs
// that moved against what is around them and holes that opened or closed (EditMoves), the unchanged proof, the spots to
// watch (at most `maxSpots`, the rest counted), what could not be checked, and a one-line summary that names the
// unverified parts. Its JSON (`json()`): snake_case keys, seconds to the millisecond.
// What it may claim: "unchanged" only for runs matched in order, or out of order because they followed a moment, whose pairs did not drift and
// whose shift is explained;
// "clean" for a cut only on a measured pause; "unverified" wherever an input is missing or ambiguous. The default is never
// "clean".
// The fixes it offers (EditFixes) are proposed from it and checked by the App's dry run, which fills `fixes`.
// What it doesn't: the steps it is made of (EditDiff, EditPairs, EditWords, EditCuts), the smaller parts (EditReceiptParts,
// EditReceiptSummary), timing and the next step (the App adds those).

public struct EditReceipt: Codable, Equatable, Sendable {
    public var summary: String
    /// Which revision of the word index both snapshots were read with.
    public var wordsRevision: String
    public var output: [OutputChange]
    public var words: Words
    public var cuts: [ReceiptCut]
    public var sync: [SyncFinding]
    public var replacedSound: [ReplacedSound]
    public var subtitles: [SubtitleMismatch]
    public var frameRate: [FrameRateMismatch]
    public var changes: [RunChangeEntry]
    /// Runs that moved against what is around them, unexplained by edits before them.
    public var moves: [MovedRuns]
    /// Holes on V1's picture or a sound track that opened, grew, shrank or closed.
    public var gaps: [GapChange]
    public var items: [ItemChange]
    public var unchanged: Unchanged
    public var spots: [Spot]
    public var moreSpots: Int
    public var couldNotCheck: [String]
    /// Fixes that keep every heard word, for this receipt's frozen "after" (EditFixes; filled by the App after its dry run).
    public var fixes: ReceiptFixes?
    /// What the round did to code shots and to what follows their moments (EditMoments); nil, and not in the JSON, when there is
    /// nothing of it: a receipt without code shots is byte for byte what it was.
    public var moments: ReceiptMoments?
    /// Every spot, merged and in time order, before the cap (`spots` is its first `maxSpots`, `moreSpots` the rest): the
    /// person's rows rank the problems from it, so one past the cap still leads (Codex CXRCPT5). Not in the JSON, so the AI's
    /// spots, their order and `more_spots` stay as they were; empty in a receipt read back from JSON.
    public var allSpots: [Spot] = []
    /// The pairs found drifted, and those still out of step as before, at the offset they are in step at, bound to their clips
    /// and media (EditPairs): the reads after judge them by it. Not in the JSON.
    public var pairsInStep: [PairInStep] = []

    private enum CodingKeys: String, CodingKey {
        case summary, wordsRevision, output, words, cuts, sync, replacedSound, subtitles, frameRate, changes, moves, gaps, items
        case unchanged, spots, moreSpots, couldNotCheck, fixes, moments
    }

    public struct Words: Codable, Equatable, Sendable {
        public var lost: [WordPassage]
        public var added: [WordPassage]
        public var clipped: [ClippedWord]
        public var unknown: [UnknownWords]
    }

    /// A cut as the receipt reports it: clean only on a measured pause on every side.
    public struct ReceiptCut: Codable, Equatable, Sendable {
        public var at: Double
        public var track: String
        public var place: EditCut.Place
        public var outgoing: CutSide?
        public var incoming: CutSide?
        public var clean: Bool
        public var clickHint: ClickHint?
    }

    /// Everything outside the edited spans.
    public struct Unchanged: Codable, Equatable, Sendable {
        /// Runs matched in order, or that followed their code shot's moment past others, whose pairs stayed in step and whose shift is explained.
        public var runs: Int
        /// Of those, how many shifted (explained by edits before them on their track, V1's picture or a moment).
        public var moved: Int
        /// Tracks with no change at all.
        public var tracks: [String]
    }

    /// Whether the round changed nothing the receipt reports.
    public var isEmpty: Bool {
        output.isEmpty && words.lost.isEmpty && words.added.isEmpty && words.clipped.isEmpty && cuts.isEmpty && sync.isEmpty
            && replacedSound.isEmpty && subtitles.isEmpty && frameRate.isEmpty && changes.isEmpty && moves.isEmpty && gaps.isEmpty
            && items.isEmpty && (moments?.isEmpty ?? true)
    }

    /// The receipt for `before` → `after`, with the cuts the App judged (`EditCuts.exposed` of the same diff, verdicts and
    /// levels filled in) and the frozen word revision.
    public static func make(diff: EditDiff, cuts judged: [EditCut], words: WordRevision) -> EditReceipt {
        let tolerances = diff.tolerances
        let pairs = EditPairs.check(diff)
        let picture = PictureShifts(diff.track("picture:main")), followed = diff.followedShifts
        let moves = diff.tracks.flatMap { track in
            EditMoves.moved(track, picture: track.track == "picture:main" ? nil : picture, moments: followed, epsilon: tolerances.epsilon)
        }
        let moments = EditMoments.section(diff)
        let subtitles = EditReceiptParts.subtitleMismatches(diff, moves: moves, words: words)
        let changes = EditWords.changes(diff, words: words)
        let clipped = EditCuts.clipped(judged, words: words)
        let cuts = judged.map { cut in
            ReceiptCut(at: cut.at, track: cut.trackName, place: cut.place, outgoing: cut.outgoing, incoming: cut.incoming,
                       clean: !cut.sides.isEmpty && cut.sides.allSatisfy { $0.verdict?.isClean == true },
                       clickHint: EditCuts.clickHint(cut, tolerances: tolerances))
        }
        var receipt = EditReceipt(
            summary: "", wordsRevision: words.revision, output: diff.output,
            words: Words(lost: changes.lost, added: changes.added, clipped: clipped,
                         unknown: EditWords.merged(changes.unknown + EditCuts.uncoveredEdges(judged, words: words, reach: tolerances.edgeReach))),
            cuts: cuts, sync: pairs.sync, replacedSound: pairs.replaced,
            subtitles: subtitles.found,
            frameRate: EditReceiptParts.frameRateMismatches(diff),
            changes: EditReceiptParts.runChanges(diff, partRenders: moments?.partRenders ?? []), moves: moves,
            gaps: diff.tracks.flatMap { EditMoves.gaps($0, epsilon: diff.tolerances.epsilon) },
            items: diff.items, unchanged: unchanged(diff, unsettled: pairs.unsettled, drawnAgain: Set(moments?.drawnAgain.map(\.shot) ?? [])),
            spots: [], moreSpots: 0, couldNotCheck: [], moments: moments
        )
        let spots = EditReceiptSummary.spots(receipt, diff: diff)
        receipt.allSpots = spots
        receipt.pairsInStep = pairs.inStep
        receipt.spots = Array(spots.prefix(tolerances.maxSpots))
        receipt.moreSpots = max(0, spots.count - tolerances.maxSpots)
        receipt.couldNotCheck = EditReceiptSummary.couldNotCheck(receipt, diff: diff, uncheckedCues: subtitles.unchecked)
        receipt.summary = EditReceiptSummary.summary(receipt)
        return receipt
    }

    /// The fixes the App's dry run found ready (and the held ones), with the summary line saying how many are ready.
    public mutating func setFixes(_ fixes: ReceiptFixes?) {
        self.fixes = fixes
        summary = EditReceiptSummary.summary(self)
    }

    /// The heard source the frozen revision has no words for: the changed runs (removed material included) and the
    /// seconds around every new cut's side. The App transcribes exactly these before it reads the revision again.
    public static func missingWords(_ diff: EditDiff, words: WordRevision) -> [UnknownWords] {
        EditWords.merged(EditWords.changes(diff, words: words).unknown
            + EditCuts.uncoveredEdges(EditCuts.exposed(diff), words: words, reach: diff.tolerances.edgeReach))
    }

    /// `drawnAgain`: code shots drawn again under another movie with their page unchanged (EditMoments): a change, never unchanged;
    /// nor is any run whose frames came from another movie, whichever clips play it (EditMomentShots).
    static func unchanged(_ diff: EditDiff, unsettled: Set<String>, drawnAgain: Set<String> = []) -> Unchanged {
        var runs = 0, moved = 0
        var quiet: [String] = []
        let shots = EditMomentShots(diff)
        let picture = PictureShifts(diff.track("picture:main")), followed = diff.followedShifts
        for track in diff.tracks {
            let movers = EditMoves.movers(track, picture: track.track == "picture:main" ? nil : picture, moments: followed,
                                          epsilon: diff.tolerances.epsilon)
            // A run whose media identity isn't proven on both sides can't be called unchanged (named under could_not_check), nor
            // one with a code shot drawn again.
            let same = track.unchanged + track.crossed
            let unproven = Set(same.filter { !track.before[$0.before].assetProven || !track.after[$0.after].assetProven
                || (!drawnAgain.isEmpty && !drawnAgain.isDisjoint(with: track.after[$0.after].pieces))
                || (track.kind == .picture && !shots.sameMovies(track.before[$0.before], track.after[$0.after])) }.map(\.after))
            for pair in same where !unsettled.contains("\(track.track)#\(pair.after)") && !movers.contains(pair.after)
                && !unproven.contains(pair.after) {
                runs += 1
                if abs(track.after[pair.after].start - track.before[pair.before].start) > diff.tolerances.epsilon { moved += 1 }
            }
            let touched = !track.spans.isEmpty || diff.crossMoves.contains { $0.beforeTrack == track.track || $0.afterTrack == track.track }
                || !track.crossed.isEmpty || same.contains { unsettled.contains("\(track.track)#\($0.after)") } || !movers.isEmpty || !unproven.isEmpty
            if !touched { quiet.append(track.name + (track.kind == .sound ? " sound" : " picture")) }
        }
        return Unchanged(runs: runs, moved: moved, tracks: quiet)
    }

    /// The receipt as JSON: snake_case keys, seconds to the millisecond, levels to a tenth of a dB.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(EditReceiptRounding.rounded(self))
    }
}
