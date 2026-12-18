import Foundation
import SrtFlowShared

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
        /// Pairs of a picture and another file's sound known in step at another offset than `state` may hold (EditPairs):
        /// each drift a read found, and each resync applied, kept from baseline to baseline.
        var inStep: [PairInStep] = []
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
    /// document changed or a newer receipt already moved it. `drifted`: the pairs it found out of step, at the offset they were
    /// in step at.
    func advance(_ project: VideoEditProject, generation: Int, to after: TimelineState,
                 identities: [String: EditAssetKeys.Identity], receipt: Int, drifted: [PairInStep] = []) {
        guard project.documentGeneration == generation else { return }
        let existing = baselines[project.shortID].flatMap { $0.generation == generation ? $0 : nil }
        if let existing, existing.receipt > receipt { return }
        baselines[project.shortID] = Baseline(generation: generation, state: after, receipt: receipt, identities: Task { identities },
                                              inStep: PairInStep.merged(existing?.inStep ?? [], drifted))
    }

    /// A resync put these pairs back in step: the next reads judge them by that offset, whatever the baseline holds (a read
    /// before the fix may have left it at the drift, a `since` read never moves it). A pair the rolling reads already know in
    /// step keeps that offset: a `since` read compares with an older state, which may hold the pair drifted.
    func noteInStep(_ project: VideoEditProject, _ pairs: [PairInStep]) {
        guard !pairs.isEmpty, var baseline = baseline(of: project) else { return }
        baseline.inStep = PairInStep.merged(pairs, baseline.inStep)
        baselines[project.shortID] = baseline
    }
}
