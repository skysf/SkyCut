import Foundation

// MARK: - "Since my last look": the edit receipt's rolling baseline per project document (plan section 7)
//
// What it covers: one baseline per open project and document generation, in memory like the round's snapshot. Captured just
// before the first change of that document commits (the timeline's one writer passes the state it replaces: router calls,
// jobs that land outside them such as a voice change or an upscale, and the person's own edits alike), with the identity of
// each media file it plays (a `stat` each, off the main thread), so a file replaced later can't pass for the one the
// baseline played. Advanced only by a completed receipt, only to the exact "after" state it compared (with the identities
// frozen with it), and only forward: a receipt that finishes after a newer one doesn't move it back; a failed or unfinished
// one doesn't move it. After a restart there is none: the answer asks for `since`. Every AI session and the person share
// one baseline per document: any completed read moves it for all of them.
// What it doesn't: comparing (EditReceiptTool, SrtFlowShared), saved versions (ProjectVersionStore).

@MainActor
final class EditReceiptBaselines {
    static let shared = EditReceiptBaselines()

    struct Baseline {
        let generation: Int
        var state: TimelineState
        /// The receipt that set it (0: captured at the first change).
        var receipt: Int
        /// Its media files' identities as they were when it was taken (EditAssetKeys).
        var identities: Task<[String: EditAssetKeys.Identity], Never>
    }

    private var baselines: [String: Baseline] = [:]
    private var receipts = 0

    /// A change to `project` is about to be visible; `before` is the timeline it replaces. Captured once per document.
    func noteCommit(_ project: VideoEditProject, before: TimelineState) {
        if let existing = baselines[project.shortID], existing.generation == project.documentGeneration { return }
        baselines[project.shortID] = Baseline(generation: project.documentGeneration, state: before, receipt: 0,
                                              identities: EditAssetKeys.capture(before))
    }

    /// The baseline of the project's current document; nil when nothing changed since SkyCut started or the document did.
    func baseline(of project: VideoEditProject) -> Baseline? {
        guard let baseline = baselines[project.shortID], baseline.generation == project.documentGeneration else { return nil }
        return baseline
    }

    /// A number for a receipt starting now: later receipts get larger ones.
    func nextReceipt() -> Int {
        receipts += 1
        return receipts
    }

    /// Receipt `receipt` completed, comparing up to `after` on document `generation`: the baseline moves there, unless the
    /// document changed or a newer receipt already moved it.
    func advance(_ project: VideoEditProject, generation: Int, to after: TimelineState,
                 identities: [String: EditAssetKeys.Identity], receipt: Int) {
        guard project.documentGeneration == generation else { return }
        if let existing = baselines[project.shortID], existing.generation == generation, existing.receipt > receipt { return }
        baselines[project.shortID] = Baseline(generation: generation, state: after, receipt: receipt, identities: Task { identities })
    }
}
