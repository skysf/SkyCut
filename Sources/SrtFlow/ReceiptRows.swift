import Foundation
import SrtFlowShared

// MARK: - The popover's rows: one time per place, problems first (edit receipt plan section 9; the user's notes, 2026-12-18)
//
// What it covers: what each row of the AI banner popover's receipt shows and where a click on it lands. A spot's row names its
// lead reason (EditReceiptRows: the first by priority) and shows that reason's own time (the change itself, not the spot's
// padded start); a held fix's row shows the fix's own time. A click on any row lands a spot's padding before that time, never
// before the film's start (EditTolerances.landing), paused, so Play shows the change coming. The spots' rows come problems
// first (needs a look, then unverified, then plain changes, each by time: `EditReceipt.spotRows`), ranked from every spot,
// those past the receipt's cap of listed spots too; the first `limit` are shown and the rest counted once. "Watch only these
// spots" doesn't use these rows: it plays every listed spot whole, in time order (SpotPlayer).
// What it doesn't: the order and the groups (SrtFlowShared's EditReceiptRows), the words (ReceiptWords), the view
// (AIRoundReceiptView).

/// One row of the popover's receipt.
struct ReceiptRow: Equatable {
    /// The change's own time (timeline seconds), as the row shows it.
    let time: Double
    /// Where a click puts the playhead: a spot's padding before `time`.
    let landing: Double
    let text: String
    let help: String
}

enum ReceiptRows {
    /// How many spots, and how many held fixes, are listed.
    static let limit = 4

    /// The spots' rows, problems first (from every spot, past the receipt's cap too), the first `limit`; and how many more
    /// there are, each counted once.
    static func spots(_ receipt: EditReceipt) -> (rows: [ReceiptRow], more: Int) {
        let ordered = receipt.spotRows
        let rows = ordered.prefix(limit).map { spot -> ReceiptRow in
            guard let lead = spot.lead else { return row(at: spot.from, L10n("Edited here"), help: L10n("Edited here")) }
            return row(at: lead.at, ReceiptWords.reason(lead.reason), help: ReceiptWords.reasons(spot))
        }
        return (rows, ordered.count - rows.count + receipt.unrankedSpots)
    }

    /// The held fixes' rows (after "Fix these"), the first `limit`, each at the fix's own time.
    static func held(_ held: [HeldFix]) -> [ReceiptRow] {
        held.prefix(limit).map { row(at: $0.at, ReceiptWords.held($0.reason), help: ReceiptWords.held($0.reason)) }
    }

    private static func row(at time: Double, _ text: String, help: String) -> ReceiptRow {
        ReceiptRow(time: time, landing: EditReceiptAnalysis.tolerances.landing(before: time), text: text, help: help)
    }
}
