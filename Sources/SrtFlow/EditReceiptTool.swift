import Foundation
import SrtFlowMCPKit
import SrtFlowShared

// MARK: - get_timeline changes=true: what changed since the AI's last look (docs/plans/2026-12-17-edit-receipt.md section 7)
//
// What it covers: the AI's way to the edit receipt. On the project's line it only freezes its inputs (the timeline now, the
// rolling baseline or the saved version named by `since`, the project's folder) and lets the line go at once; the analysis
// runs off the line (EditReceiptAnalysis). The router times the call like a slow look (about 25 s from arrival, then a job
// for get_job: AILookCall). Read-only: it starts no round and writes no timeline or file (a saved version is read without
// the motion marks an opened project writes; the word index may gain words from the receipt's own transcription). A completed
// receipt moves the rolling baseline to the state it compared, unless its words can still be got by reading again (a busy
// transcription slot); `since` leaves it. Every read also lists the fixes that keep every heard word, for its frozen "after"
// (revision `<project>-r<receipt>`), with what the person changed by hand held back; the latest read's are kept for
// `edit_clips apply_fixes` and the banner (EditFixLedger).
// What it doesn't: the baseline (EditReceiptBaselines), the analysis, the guide's wording (MCPGuideTimelineEditTopics).

@MainActor
enum EditReceiptTool {
    static func asksForChanges(_ tool: MCPToolName, _ args: AIToolArguments) -> Bool {
        tool == .getTimeline && ((try? args.bool("changes")) == true || args.has("since"))
    }

    static let job = AILookCall.JobShape(kind: .changes, nextStep: "The changes are still being checked (reading the media, "
        + "judging cuts, transcribing missing words). Call get_job with this job_id and wait_seconds 30 until the status is done: "
        + "the changes come back there. Do not ask again meanwhile; cancel_job stops it.")

    static func changes(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let arrived = Date()
        let after = project.state, generation = project.documentGeneration, folder = project.documentURL
        let afterFiles = EditAssetKeys.capturedURLs(of: after), linkage = project.linkageEnabled
        let receipt = EditReceiptBaselines.shared.nextReceipt()
        let before: TimelineState, compared: String
        let beforeIdentities: [String: EditAssetKeys.Identity]
        if let since = try args.string("since")?.trimmingCharacters(in: .whitespaces) {
            let version = try savedVersion(since, of: project)
            AICallLines.letGo()   // read off the line: a version file may sit on a slow drive
            // Read only: no motion mark or anything else written for a comparison.
            let loaded = try await Task.detached(priority: .userInitiated) {
                try VideoEditProjectIO.load(from: version.url, markingPlainUses: false)
            }.value
            before = loaded.timeline
            // A file touched after the version was saved (written, renamed or copied into place, even with an older
            // modification time) can't prove it is the one the version played: unproven (Codex CXRCPT2 I); nor can one the
            // loader found elsewhere, by a bookmark, a relative path or the same name (Codex CXRCPT3 I).
            let files = EditAssetKeys.capturedURLs(of: before), savedAt = version.savedAt.timeIntervalSince1970
            let relinked = loaded.relinked
            beforeIdentities = await Task.detached(priority: .userInitiated) {
                EditAssetKeys.identities(of: files).filter { $0.value.untouched(since: savedAt) && !relinked.contains($0.key) }
            }.value
            compared = "saved version \(version.id)"
        } else if let baseline = EditReceiptBaselines.shared.baseline(of: project) {
            AICallLines.letGo()
            before = baseline.state
            beforeIdentities = await baseline.identities.value
            compared = baseline.receipt == 0 ? "before the first change since SkyCut opened this project" : "your last read of the changes"
        } else {
            AICallLines.letGo()
            return .ok(noBaseline(project))
        }
        let frozen = Date()
        let afterIdentities = await Task.detached(priority: .userInitiated) { EditAssetKeys.identities(of: afterFiles) }.value
        // The fixes for the frozen "after": what the person changed by hand so far is held back (HandsOffRecorder).
        await HandsOffRecorder.of(project).settle(project)
        let fixing = EditReceiptAnalysis.Fixing(revision: "\(project.shortID)-r\(receipt)", linkage: linkage,
                                                handsOff: HandsOffRecorder.of(project).stored(for: project))
        let outcome = try await EditReceiptAnalysis.run(before: before, after: after, projectURL: folder,
                                                        beforeIdentities: beforeIdentities, afterIdentities: afterIdentities,
                                                        fixing: fixing)
        try Task.checkCancellation()
        // Words a later read can still get (a busy transcription slot): the baseline stays, so that read compares this again.
        if args.has("since") == false, !outcome.retryable {
            EditReceiptBaselines.shared.advance(project, generation: generation, to: after, identities: afterIdentities, receipt: receipt)
        }
        if let dry = outcome.fixes, let inputs = outcome.fixInputs {
            EditFixLedger.shared.record(.init(project: project.shortID, generation: generation, receipt: receipt, revision: fixing.revision,
                                              after: after, canonical: outcome.canonicalAfter, inputs: inputs, ready: dry.ready,
                                              held: outcome.receipt.fixes?.held ?? [], report: outcome.receipt))
        }
        var payload: [String: JSONValue] = [
            "changes": outcome.json,
            "compared": .string("\(compared) → now"),
            "timing": [
                "freeze_ms": .number((frozen.timeIntervalSince(arrived) * 1000).rounded()),
                "analysis_ms": .number((outcome.analysis * 1000).rounded()),
                "waiting_for_inputs_ms": .number((outcome.waiting * 1000).rounded())
            ],
            "next_step": .string(nextStep(outcome.receipt))
        ]
        if !outcome.notes.isEmpty { payload["notes"] = .array(outcome.notes.map(JSONValue.string)) }
        return .ok(.object(payload))
    }

    /// `since=<version id>`: one of this project's saved versions; otherwise the parameter contract's error with the ids there are.
    private static func savedVersion(_ requested: String, of project: VideoEditProject) throws -> ProjectVersion {
        let store = ProjectVersionStore.for(project)
        store.refresh()
        if let number = ProjectVersionFiles.number(fromID: requested), let version = store.versions.first(where: { $0.number == number }) {
            return version
        }
        let allowed = store.versions.map(\.id)
        var details: [String: JSONValue] = [
            "status": "invalid_parameter", "parameter": "since", "requested": .string(requested),
            "allowed": .array(allowed.map(JSONValue.string)), "retryable": false
        ]
        if let first = allowed.first { details["suggested"] = .string(first) }
        throw AIToolError(allowed.isEmpty
            ? "This project has no saved versions to compare with. Call get_timeline changes=true without since."
            : "There is no saved version \(requested) for this project; it has \(allowed.joined(separator: ", ")).", details: details)
    }

    /// No baseline: nothing changed since SkyCut started (or opened this document), or SkyCut restarted since the last read.
    private static func noBaseline(_ project: VideoEditProject) -> JSONValue {
        let store = ProjectVersionStore.for(project)
        store.refresh()
        var answer: [String: JSONValue] = [
            "changes": ["status": "no_baseline", "summary": "SkyCut has no record of a change to this project since it opened it in this run."],
            "next_step": .string(store.versions.isEmpty
                ? "Nothing to compare with yet: edits from now on are compared with this state. Read the changes after your edits."
                : "To compare with a saved version (for example the round's before_round_version), call get_timeline changes=true since=<id>.")
        ]
        if !store.versions.isEmpty { answer["versions"] = .array(store.versions.prefix(10).map { .string($0.id) }) }
        return .object(answer)
    }

    private static func nextStep(_ receipt: EditReceipt) -> String {
        if receipt.isEmpty, receipt.couldNotCheck.isEmpty { return "Nothing changed. Report to the user that the rest is unchanged." }
        if receipt.isEmpty {
            return "Nothing changed that SkyCut could check, but could_not_check lists what it couldn't: tell the user, and "
                + "transcribe or relink what it names before you call the rest unchanged."
        }
        var steps = ["look or listen at the spots"]
        if let fixes = receipt.fixes, !fixes.ready.isEmpty {
            steps.insert("apply the \(fixes.ready.count) ready fix(es) with edit_clips apply_fixes=\(fixes.revision) (in request-approval "
                + "mode it asks you to ask the user first)", at: 0)
        }
        // Cuts on speech a ready fix doesn't move: by hand, as before.
        let fixed = Set(receipt.fixes?.ready.filter { $0.kind == .cutIntoPause }.map { "\($0.clip)@\($0.at)" } ?? [])
        let onSpeech = receipt.cuts.flatMap { [$0.outgoing, $0.incoming].compactMap { $0 } }.filter { $0.verdict?.kind == .onSpeech }
        if onSpeech.contains(where: { !fixed.contains("\($0.clip)@\($0.at)") }) {
            steps.append("move \(fixed.isEmpty ? "" : "the other ")cuts on speech to their suggested_source_in / suggested_source_out "
                + "with edit_clip")
        }
        if receipt.sync.contains(where: { $0.status != .unlinked }) { steps.append("put pictures and their sound back in step") }
        if receipt.sync.contains(where: { $0.status == .unlinked }) {
            steps.append("link pictures and their own sound again (sync unlinked) unless that was meant")
        }
        if !receipt.moves.isEmpty { steps.append("check that what moved (moves) still meets the music, graphics and words around it") }
        if !receipt.gaps.isEmpty { steps.append("close or fill the gaps that opened (gaps) unless the silence or black is wanted") }
        if !receipt.words.unknown.isEmpty { steps.append("transcribe the files in words.unknown to check their words") }
        return "Then " + steps.joined(separator: ", ") + "; tell the user which spots to watch."
    }
}
