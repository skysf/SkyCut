import Foundation

// MARK: - The numbers the person sees for a round, defined once from the receipt's own fields (edit receipt plan section 9)
//
// What it covers: three of the four counts in the AI banner's popover, from a receipt alone:
// - changed: what the round changed: the whole film's properties (`output`), every run change (`changes`), runs that moved
//   against what is around them (`moves`), holes that opened or closed (`gaps`), texts, shapes, filters and subtitle cues
//   (`items`), and a code shot's moments that moved, appeared, went or are no longer shown, shots drawn again and ties made,
//   removed or changed (`moments`);
// - needs a look: the findings a person should watch: each cut with a side on speech or on other sound, a click hint, or a
//   word it splits, counted once per cut; a split word at no listed cut; each picture out of step with its own sound or no
//   longer linked to it; each replaced sound that needs a look at the lips; each subtitle that no longer matches the words
//   heard; each clip added at a frame rate that doesn't fit; each tied item off its code shot's moment, each item no longer on
//   one, each shot drawn with a simpler method (`moments`);
// - unverified: the parts SkyCut could not check, as `could_not_check` names them.
// The summary line the AI reads counts with the same numbers, and each spot reason's group (EditReceiptRows) puts it where
// these count it. The fourth, fixed, is not the receipt's: the App counts the fixes applied in the round, by the AI or the
// person (AIRound), since a later read starts with none applied.
// What it doesn't: the findings themselves (EditReceipt and its steps), how the App shows them.

/// What the person's one line of counts says about a receipt.
public struct ReceiptCounts: Equatable, Sendable {
    public var changed: Int
    public var needsLook: Int
    public var unverified: Int

    public init(changed: Int, needsLook: Int, unverified: Int) {
        self.changed = changed
        self.needsLook = needsLook
        self.unverified = unverified
    }
}

extension EditReceipt {
    /// The counts, as the header defines them.
    public var counts: ReceiptCounts {
        let changed = output.count + changes.count + moves.count + gaps.count + items.count + (moments?.changedCount ?? 0)
        var needsLook = 0
        // A word split by a side of a listed cut is that cut's finding: the cut counts once, however many words it splits.
        func splits(_ word: ClippedWord, by cut: ReceiptCut) -> Bool {
            [cut.outgoing, cut.incoming].contains { side in side.map { $0.clip == word.clip && abs($0.at - word.at) < 1e-9 } == true }
        }
        for cut in cuts {
            let verdicts = [cut.outgoing, cut.incoming].compactMap { $0?.verdict?.kind }
            if verdicts.contains(.onSpeech) || verdicts.contains(.onSound) || cut.clickHint != nil
                || words.clipped.contains(where: { splits($0, by: cut) }) {
                needsLook += 1
            }
        }
        needsLook += words.clipped.filter { word in !cuts.contains { splits(word, by: $0) } }.count
        needsLook += sync.filter { $0.status != .unverified }.count
        needsLook += replacedSound.filter { $0.status == .needsLook }.count
        needsLook += subtitles.count + frameRate.count
        // A code shot's: each tied item off its moment, each item no longer on one, each simpler drawing (code-shots plan 9).
        needsLook += moments?.needsLookCount ?? 0
        return ReceiptCounts(changed: changed, needsLook: needsLook, unverified: couldNotCheck.count)
    }
}
