import Foundation
import SrtFlowMCPKit
import SrtFlowShared

// MARK: - The edit receipt's analysis, off the project's line (docs/plans/2026-12-17-edit-receipt.md sections 5.2, 6)
//
// What it covers: from two frozen timelines to the receipt's JSON. The media's content hashes per side, from the files'
// identities captured with that side (EditAssetKeys: a whole file read on its own queue when this Mac doesn't know it yet;
// a file changed since is unproven), both snapshots and the diff (off the main thread), one frozen revision
// of the project's word index (filled first by the receipt's transcription job where heard words are missing), the new
// cuts judged by the cut judge with their levels, then SrtFlowShared's receipt. It reports its time: the analysis as a
// whole, and how much of it was waiting for inputs (hashes, words, levels).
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
    }

    /// The rules the receipt applies, each from where it lives in the App.
    static var tolerances: EditTolerances {
        EditTolerances(epsilon: TimelineLinkage.epsilon, replacementSlack: VoiceChangeLanding.slack)
    }

    /// `beforeIdentities` / `afterIdentities`: each side's media files as they were when it was taken (EditAssetKeys); nil
    /// takes them now (two states whose files didn't change since, as in the checks).
    static func run(before: TimelineState, after: TimelineState, projectURL: URL?,
                    beforeIdentities: [String: EditAssetKeys.Identity]? = nil,
                    afterIdentities: [String: EditAssetKeys.Identity]? = nil) async throws -> Outcome {
        let started = Date()
        var waiting = 0.0, notes: [String] = [], retryable = false
        var mark = Date()
        let resolved = await EditAssetKeys.resolve(
            before: before, beforeIdentities: await identities(beforeIdentities, before),
            after: after, afterIdentities: await identities(afterIdentities, after)
        )
        let (beforeKeys, keys) = (resolved.before, resolved.after)
        waiting += Date().timeIntervalSince(mark)
        try Task.checkCancellation()
        let tolerances = Self.tolerances
        let provenance = AIListenVoiceCheck.provenance()
        let diff = await Task.detached(priority: .userInitiated) {
            EditDiff.make(before: EditSnapshotAdapter.snapshot(of: before, keys: beforeKeys, provenance: provenance),
                          after: EditSnapshotAdapter.snapshot(of: after, keys: keys, provenance: provenance), tolerances: tolerances)
        }.value
        let assets = Set(diff.tracks.flatMap { $0.before + $0.after }.map(\.asset))
        mark = Date()
        var (words, unusable) = await revision(projectURL, assets: assets)
        if projectURL == nil { notes.append("This project was never saved, so it has no word index: words are unverified.") }
        let scanned = words
        let missing = await Task.detached(priority: .userInitiated) { EditReceipt.missingWords(diff, words: scanned) }.value
        if !missing.isEmpty, let projectURL, EditReceiptTranscription.enabled {
            let filled = try await EditReceiptTranscription.fill(missing, before: before, after: after, beforeKeys: beforeKeys,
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
        let (receipt, json) = await Task.detached(priority: .userInitiated) { () -> (EditReceipt, JSONValue) in
            let receipt = EditReceipt.make(diff: diff, cuts: cuts, words: frozenWords)
            return (receipt, (try? receipt.json()).flatMap { try? JSONValue.decode($0) } ?? .string(receipt.summary))
        }.value
        return Outcome(receipt: receipt, json: json, analysis: Date().timeIntervalSince(started), waiting: waiting, notes: notes,
                       retryable: retryable)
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
