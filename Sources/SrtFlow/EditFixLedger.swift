import Foundation
import SrtFlowShared

// MARK: - The latest receipt's fixes per project document and reader (plan section 8; PR 2 part B: two readers)
//
// What it covers: what the last completed changes read of a project found, kept in memory per project document and per reader,
// so its fixes can be applied later through one path (EditFixApply): the revision (`<project>-r<receipt>`), the frozen "after"
// and its canonical form (the project must still equal it), the Linkage switch it was read with, the dry run's inputs, the
// ready fixes (with the values the dry run set) and the held ones, and the receipt itself. Two readers keep their own entry:
// the AI's reads (`get_timeline changes=true`, applied by `edit_clips apply_fixes`) and the AI banner's popover (its read since
// the round's "before" version, applied by "Fix these"), so a popover read never makes the AI's still-current revision stale
// and the AI's next read never replaces the popover's. A newer read of the same reader replaces its entry, an older one
// finishing late never does (nor one of an older document); applying an entry's fixes marks them applied, and both revisions
// then no longer match the project (each apply checks the project still equals its read, and that its entry is still the
// reader's latest). Forgotten when the project closes; nothing survives a restart.
// What it doesn't: reading the changes (EditReceiptTool), applying (EditFixApply).

@MainActor
final class EditFixLedger {
    static let shared = EditFixLedger()

    /// Who read the changes: each keeps its own latest fixes.
    enum Reader: Hashable {
        /// The AI's `get_timeline changes=true` (rolling baseline or `since`).
        case ai
        /// The AI banner's popover (RoundReceiptStore).
        case popover
    }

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

    private struct Key: Hashable {
        let project: String
        let reader: Reader
    }

    private var entries: [Key: Entry] = [:]

    /// A completed read's fixes: kept unless the same reader's entry here is newer, of a later document (generations only grow)
    /// or a later read of the same one: a late result of an older document never replaces a newer entry (Codex CXRCPT5).
    func record(_ entry: Entry, reader: Reader) {
        let key = Key(project: entry.project, reader: reader)
        if let existing = entries[key], (existing.generation, existing.receipt) > (entry.generation, entry.receipt) { return }
        entries[key] = entry
    }

    /// The reader's latest read's fixes for the project's current document.
    func latest(for project: VideoEditProject, reader: Reader) -> Entry? {
        guard let entry = entries[Key(project: project.shortID, reader: reader)], entry.generation == project.documentGeneration else {
            return nil
        }
        return entry
    }

    func markApplied(_ fixes: [ReceiptFix], project: VideoEditProject, revision: String, reader: Reader) {
        let key = Key(project: project.shortID, reader: reader)
        guard entries[key]?.revision == revision else { return }
        entries[key]?.applied += fixes
    }

    func forget(_ project: VideoEditProject) {
        entries[Key(project: project.shortID, reader: .ai)] = nil
        entries[Key(project: project.shortID, reader: .popover)] = nil
    }
}
