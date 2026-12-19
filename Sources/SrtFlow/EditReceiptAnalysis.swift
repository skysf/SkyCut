import Foundation
import SrtFlowMCPKit
import SrtFlowShared

// MARK: - The edit receipt's analysis, off the project's line (docs/plans/2026-12-17-edit-receipt.md sections 5.2, 6)
//
// What it covers: from two frozen timelines to the receipt's JSON. The media's content hashes per side, from the files'
// identities captured with that side (EditAssetKeys: a whole file read on its own queue when this Mac doesn't know it yet;
// a file changed since is unproven), both snapshots and the diff (off the main thread), one frozen revision
// of the project's word index (filled first by the receipt's transcription job where heard words are missing), the new
// cuts judged by the cut judge with their levels, then SrtFlowShared's receipt (with its code shots: what both movies' receipts prove a
// part render kept, and the Linkage switch frozen with the "after"). When asked
// (`Fixing`), also the fixes that keep every heard word (EditFixes) and their dry run on the frozen "after" (EditFixDryRun),
// with what the person changed by hand as hands-off ranges. It reports its time: the analysis as a whole, and how much of it was waiting for inputs (hashes,
// words, levels).
// What it doesn't: what is frozen or when the baseline moves (EditReceiptTool), the comparison itself (SrtFlowShared).

@MainActor
enum EditReceiptAnalysis {
    struct Outcome {
        var receipt: EditReceipt
        var json: JSONValue
        /// Seconds: the whole analysis, and the part spent waiting for hashes, words and levels.
        var analysis: Double
        var waiting: Double
        var notes: [String]
        /// Words could not be filled for a reason a later read can get past (the transcription slot was busy, recognition
        /// failed): the rolling baseline must not move, so that read compares the same change again.
        var retryable = false
        /// The fixes' dry run and what it was measured with, when they were asked for.
        var fixes: EditFixDryRun.Result?
        var fixInputs: EditFixDryRun.Inputs?
    }

    /// What the fixes are proposed with: the revision they are for, the Linkage switch frozen with the "after", and what the
    /// person changed by hand (settled).
    struct Fixing: Sendable {
        var revision: String
        var linkage: Bool
        var handsOff: ProjectHandsOff
    }

    /// The rules the receipt applies, each from where it lives in the App (also what a hand edit and a fix are measured with).
    nonisolated static var tolerances: EditTolerances {
        EditTolerances(epsilon: TimelineLinkage.epsilon, replacementSlack: VoiceChangeLanding.slack, fixReach: AISpeechCuts.maxShift)
    }

    /// `beforeIdentities` / `afterIdentities`: each side's media files as they were when it was taken (EditAssetKeys); nil
    /// takes them now (two states whose files didn't change since, as in the checks). `inStep`: pairs known in step at another
    /// offset than `before` holds (the rolling baseline's).
    static func run(before: TimelineState, after: TimelineState, projectURL: URL?,
                    beforeIdentities: [String: EditAssetKeys.Identity]? = nil,
                    afterIdentities: [String: EditAssetKeys.Identity]? = nil, fixing: Fixing? = nil,
                    inStep: [PairInStep] = []) async throws -> Outcome {
        let started = Date()
        var waiting = 0.0, notes: [String] = [], retryable = false
        var mark = Date()
        let resolved = await EditAssetKeys.resolve(
            before: before, beforeIdentities: await identities(beforeIdentities, before),
            after: after, afterIdentities: await identities(afterIdentities, after)
        )
        // Code shots drawn in parts this round: what both movies' receipts prove they kept (small reads; nothing hashed or written).
        var (beforeKeys, resolvedAfter) = resolved
        if EditAssetKeys.hasComposites(after) {
            (beforeKeys.movies, resolvedAfter.partRenders) = await Task.detached(priority: .userInitiated) {
                EditAssetKeys.motionProofs(before: before, beforeIdentities: resolved.before.identities, after: after,
                                           afterIdentities: resolved.after.identities)
            }.value
        }
        let keys = resolvedAfter
        waiting += Date().timeIntervalSince(mark)
        try Task.checkCancellation()
        let tolerances = Self.tolerances
        let provenance = AIListenVoiceCheck.provenance()
        let frozenBeforeKeys = beforeKeys, linkage = fixing?.linkage
        let diff = await Task.detached(priority: .userInitiated) {
            var old = EditSnapshotAdapter.snapshot(of: before, keys: frozenBeforeKeys, provenance: provenance)
            old.inStep = inStep
            let new = EditSnapshotAdapter.snapshot(of: after, keys: keys, provenance: provenance, linkage: linkage)
            return EditDiff.make(before: old, after: new, tolerances: tolerances)
        }.value
        let assets = Set(diff.tracks.flatMap { $0.before + $0.after }.map(\.asset))
        mark = Date()
        var (words, unusable) = await revision(projectURL, assets: assets)
        if projectURL == nil { notes.append("This project was never saved, so it has no word index: words are unverified.") }
        let scanned = words
        let missing = await Task.detached(priority: .userInitiated) { EditReceipt.missingWords(diff, words: scanned) }.value
        if !missing.isEmpty, let projectURL, EditReceiptTranscription.enabled {
            let filled = try await EditReceiptTranscription.fill(missing, before: before, after: after, beforeKeys: frozenBeforeKeys,
                                                                 afterKeys: keys, projectURL: projectURL)
            if let note = filled.note { notes.append(note) }
            retryable = filled.retryable
            (words, unusable) = await revision(projectURL, assets: assets)
        } else if !missing.isEmpty, projectURL != nil {
            notes.append("Transcribing is off for this run: \(missing.count) heard stretch(es) without words are unverified.")
        }
        notes += unusable.map { "Words index: \($0); its words are unknown." }
        waiting += Date().timeIntervalSince(mark)
        try Task.checkCancellation()
        mark = Date()
        let judged = words, afterKeys = keys
        let cuts = await Task.detached(priority: .userInitiated) {
            await EditCutVerdictAdapter.judge(EditCuts.exposed(diff), after: after, words: judged, keys: afterKeys,
                                              clickWindow: tolerances.clickWindow, deadline: Date().addingTimeInterval(40))
        }.value
        waiting += Date().timeIntervalSince(mark)
        let frozenWords = words
        let made = await Task.detached(priority: .userInitiated) { () -> (EditReceipt, JSONValue, EditFixDryRun.Result?, EditFixDryRun.Inputs?) in
            var receipt = EditReceipt.make(diff: diff, cuts: cuts, words: frozenWords)
            var fixes: EditFixDryRun.Result?, inputs: EditFixDryRun.Inputs?
            if let fixing {
                let placed = HandsOffRecorder.placed(fixing.handsOff)
                let found = EditFixes.propose(diff: diff, cuts: cuts, words: frozenWords, sync: receipt.sync, handsOff: placed)
                inputs = EditFixDryRun.Inputs(keys: afterKeys, words: frozenWords, roundBefore: diff.before, provenance: provenance,
                                              tolerances: tolerances, linkage: fixing.linkage, handsOff: placed)
                let dry = EditFixDryRun.run(found.proposed, on: after, base: diff.after, inputs: inputs!)
                fixes = dry
                receipt.setFixes(ReceiptFixes(revision: fixing.revision, ready: dry.ready.map(\.fix),
                                              held: (found.held + dry.held).sorted { ($0.at, $0.id) < ($1.at, $1.id) }))
            }
            let json = (try? receipt.json()).flatMap { try? JSONValue.decode($0) } ?? .string(receipt.summary)
            return (receipt, json, fixes, inputs)
        }.value
        return Outcome(receipt: made.0, json: made.1, analysis: Date().timeIntervalSince(started), waiting: waiting, notes: notes,
                       retryable: retryable, fixes: made.2, fixInputs: made.3)
    }

    private static func identities(_ given: [String: EditAssetKeys.Identity]?, _ state: TimelineState) async
        -> [String: EditAssetKeys.Identity] {
        if let given { return given }
        return await EditAssetKeys.capture(state).value
    }

    private static func revision(_ projectURL: URL?, assets: Set<String>) async -> (WordRevision, [String]) {
        guard let projectURL else { return (.empty, []) }
        return await ProjectWordStore.forProject(projectURL).revision(for: assets)
    }
}
