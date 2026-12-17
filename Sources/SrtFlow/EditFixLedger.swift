import Foundation
import SrtFlowShared

// MARK: - The latest receipt's fixes per project document (plan section 8)
//
// What it covers: what the last completed `get_timeline changes=true` of a project found, kept in memory per project document
// so its fixes can be applied later through one path (EditFixApply): the revision the AI passes back (`<project>-r<receipt>`),
// the frozen "after" and its canonical form (the project must still equal it), the Linkage switch it was read with, the
// dry run's inputs, the ready fixes (with the values the dry run set) and the held ones, and the receipt itself (what the
// banner's popover shows: part B). A newer read replaces it, an older one finishing late never does; applying them marks them
// applied, and the revision then no longer matches the project. Forgotten when the project closes; nothing survives a restart.
// What it doesn't: reading the changes (EditReceiptTool), applying (EditFixApply).

@MainActor
final class EditFixLedger {
    static let shared = EditFixLedger()

    struct Entry {
        let project: String
        let generation: Int
        let receipt: Int
        let revision: String
        let after: TimelineState
        let canonical: TimelineState?
        let inputs: EditFixDryRun.Inputs
        let ready: [FixProposal]
        let held: [HeldFix]
        /// The receipt as the read returned it.
        let report: EditReceipt
        /// The fixes applied from this entry (then the project no longer equals its revision).
        var applied: [ReceiptFix] = []
    }

    private var entries: [String: Entry] = [:]

    /// A completed read's fixes: kept unless a newer read of the same document is already here.
    func record(_ entry: Entry) {
        if let existing = entries[entry.project], existing.generation == entry.generation, existing.receipt > entry.receipt { return }
        entries[entry.project] = entry
    }

    /// The latest read's fixes for the project's current document.
    func latest(for project: VideoEditProject) -> Entry? {
        guard let entry = entries[project.shortID], entry.generation == project.documentGeneration else { return nil }
        return entry
    }

    func markApplied(_ fixes: [ReceiptFix], project: VideoEditProject, revision: String) {
        guard entries[project.shortID]?.revision == revision else { return }
        entries[project.shortID]?.applied += fixes
    }

    func forget(_ project: VideoEditProject) {
        entries[project.shortID] = nil
    }
}
