import Foundation
import SrtFlowMCPKit
import SrtFlowShared

// MARK: - The one path that applies the receipt's fixes (plan section 8; the user's decision, 2026-12-17)
//
// What it covers: applying the ready fixes of a project's latest changes read (EditFixLedger), for the AI (its own latest read:
// `edit_clips apply_fixes=<revision>`, asking first in request-approval mode: EditFixApproval) and for the person (the banner's
// "Fix these", `fromBanner`: the list the popover showed at the click, if it is still the popover's latest read, either mode,
// on the project's line like an AI call; what it ended with as kinds the popover says in the person's language,
// `BannerOutcome`). Right before anything is applied, and again
// after every wait: the same document; Stop not pressed; no job that lands on the timeline running for it; no gesture, subtitle
// or marker note open; the same Linkage switch; the project still equal to the read's frozen "after" (canonical form), and its
// media files still the ones the read was frozen with; right before the commit, the read still the reader's latest and none
// of it applied. Anything different: nothing applied, and the answer says to read again. Then every hand edit so far becomes a
// hands-off range (HandsOffRecorder.settle), the whole dry run runs again on the project as it is (EditFixDryRun: a fix that
// now touches a hands-off range or anything beyond its span is held), the state before is saved as a version
// (`before_fixes`), and the fixes land as one undo step of their own ("Apply AI Fixes"), the settled state the dry run checked,
// adopted as it is. They count as the round's own change (the AI's call context; the banner's runs in the round's), so Undo
// This Round still takes the whole round back, and the round counts them as fixed (AIRound.fixedCount, the popover's "Fixed").
// What it doesn't: which fixes there are (EditFixes, EditReceiptAnalysis), the buttons (part B of PR 2).

@MainActor
enum EditFixApply {
    struct Outcome {
        var revision: String
        var applied: [ReceiptFix]
        /// Ready at the read, held now (the dry run on the project as it is), with why.
        var held: [HeldFix]
        var version: String?
        var versionNote: String?
    }

    /// What the banner's "Fix these" ended with: kinds the popover says in the person's language (never the English why).
    enum BannerOutcome: Equatable {
        /// Applied as one undo step: the fixes that landed, and the ready ones the dry run held on the project as it is.
        case applied(fixed: [ReceiptFix], held: [HeldFix])
        /// Nothing applied: why as a kind (the English `why` is for logs and checks); nothing_applied lists the held fixes.
        case refused(BannerRefusal, why: String, held: [HeldFix])
    }

    /// The statuses the AI is told, as the banner's kinds; anything else is `failed`.
    enum BannerRefusal: String, Equatable {
        case staleRevision = "stale_revision"
        case busy
        case stopped
        case nothingToFix = "nothing_to_fix"
        case nothingApplied = "nothing_applied"
        case failed
    }

    /// The fixes' own undo step, as the Edit menu names it.
    static var undoName: String { L10n("Apply AI Fixes") }

    // MARK: The AI

    /// `edit_clips apply_fixes=<revision>` (with `confirm_token` once the user agreed, in request-approval mode).
    static func fromAI(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        if args.has("clips") { throw AIToolError("apply_fixes goes alone: leave clips out and edit clips in another call.") }
        guard let revision = try args.string("apply_fixes")?.trimmingCharacters(in: .whitespaces), !revision.isEmpty else {
            throw AIToolError("apply_fixes takes the revision of a changes read: get_timeline changes=true, its fixes.revision.")
        }
        let entry = try latest(revision, project, reader: .ai)
        try ensureUnchanged(project, entry)
        if let question = try EditFixApproval.check(args, project: project, entry: entry) { return question }
        return result(try await apply(entry, project, reader: .ai))
    }

    // MARK: The person

    /// The banner's "Fix these": the ready fixes of `revision`, the list the popover showed when the person clicked (stale once
    /// a newer popover read replaced it: never a list they didn't see), in either permission mode, through the same path as
    /// the AI's.
    static func fromBanner(_ project: VideoEditProject, revision: String) async -> BannerOutcome {
        await AIToolRouter.shared.onProjectLine(project, tool: "fix_these") {
            let round = AISession.shared.round(for: project)
            let context = AICallContext(client: round.clientName.isEmpty ? "AI" : round.clientName, project: project.shortID,
                                        stopsWith: project.shortID).within(round)
            do {
                let outcome = try await AICallContext.$current.withValue(context) { () async throws -> Outcome in
                    try await apply(try latest(revision, project, reader: .popover), project, reader: .popover)
                }
                guard !outcome.applied.isEmpty else {
                    return .refused(.nothingApplied, why: "every fix was held: " + outcome.held.map(\.why).joined(separator: "; "),
                                    held: outcome.held)
                }
                round.noteChange()
                return .applied(fixed: outcome.applied, held: outcome.held)
            } catch let error as AIToolError {
                return .refused(BannerRefusal(rawValue: error.details["status"]?.stringValue ?? "") ?? .failed, why: error.message, held: [])
            } catch {
                return .refused(.failed, why: error.localizedDescription, held: [])
            }
        }
    }

    // MARK: The one path

    private static func latest(_ revision: String, _ project: VideoEditProject, reader: EditFixLedger.Reader) throws -> EditFixLedger.Entry {
        guard let entry = EditFixLedger.shared.latest(for: project, reader: reader) else {
            throw stale("SkyCut has no list of fixes for this project (lists don't survive a restart or another document).")
        }
        guard entry.revision == revision else { throw stale("\(revision) is not the latest list of fixes for this project (\(entry.revision) is).") }
        guard entry.applied.isEmpty else { throw stale("the fixes of \(revision) were already applied.") }
        guard !entry.ready.isEmpty else {
            throw AIToolError("\(revision) has no ready fixes; its held ones say why.", details: ["status": "nothing_to_fix", "retryable": false])
        }
        return entry
    }

    private static func apply(_ entry: EditFixLedger.Entry, _ project: VideoEditProject, reader: EditFixLedger.Reader) async throws -> Outcome {
        try ensureUnchanged(project, entry)
        let recorder = HandsOffRecorder.of(project)
        await recorder.settle(project)
        try ensureUnchanged(project, entry)
        let stored = recorder.stored(for: project), base = entry.inputs, state = project.state, proposals = entry.ready
        // The media files must still be the ones the read was frozen with (a file replaced at its path keeps the timeline equal).
        let checked = await Task.detached(priority: .userInitiated) { () -> (EditFixDryRun.Result?, String?) in
            let now = EditAssetKeys.identities(of: EditAssetKeys.capturedURLs(of: state))
            if let changed = base.keys.identities.first(where: { now[$0.key] != $0.value }) { return (nil, changed.key) }
            var inputs = base
            inputs.handsOff = HandsOffRecorder.placed(stored)
            return (EditFixDryRun.run(proposals, on: state, base: nil, inputs: inputs), nil)
        }.value
        if let path = checked.1 { throw stale("a media file changed since that read (\(URL(fileURLWithPath: path).lastPathComponent)).") }
        guard let result = checked.0 else { throw stale("SkyCut could not check the fixes again.") }
        try ensureUnchanged(project, entry)
        guard project.state == state else { throw stale("the project changed while SkyCut was checking the fixes.") }
        // Still the reader's latest list, none of it applied: a read that landed while SkyCut checked replaced it.
        guard let now = EditFixLedger.shared.latest(for: project, reader: reader), now.revision == entry.revision, now.applied.isEmpty
        else { throw stale("a newer read of the changes replaced \(entry.revision).") }
        var outcome = Outcome(revision: entry.revision, applied: [], held: result.held)
        guard !result.ready.isEmpty else { return outcome }
        switch ProjectVersionStore.for(project).save(project.state, kind: .beforeFixes) {
        case .written(let version), .unchanged(let version): outcome.version = version.id
        case .notSaved(let reason): outcome.versionNote = "The state before the fixes was not saved as a version: " + versionReason(reason)
        }
        _ = AIUndoGrouping.step(project.effectiveUndoManager) {
            project.restoreTimeline(result.state)
            project.effectiveUndoManager?.setActionName(undoName)
        }
        outcome.applied = result.ready.map(\.fix)
        // A pair put back in step reads as in step from now on, whatever the rolling baseline holds (acceptance 13.5 item 1).
        let resynced = Set(outcome.applied.filter { $0.kind == .resync }.map(\.clip))
        EditReceiptBaselines.shared.noteInStep(project, entry.report.pairsInStep.filter { resynced.contains($0.sound) })
        EditFixLedger.shared.markApplied(outcome.applied, project: project, revision: entry.revision, reader: reader)
        AISession.shared.round(for: project).noteFixed(outcome.applied.count)
        return outcome
    }

    /// Everything that must hold right before fixes are applied; throws why not (nothing applied).
    static func ensureUnchanged(_ project: VideoEditProject, _ entry: EditFixLedger.Entry) throws {
        guard project.documentGeneration == entry.generation else { throw stale("another document is open in this project now.") }
        if AISession.shared.existingRound(for: project)?.phase == .stopped {
            throw AIToolError("The user pressed Stop on this project. Nothing was applied.", details: ["status": "stopped", "retryable": false])
        }
        if let job = landingJob(project) { throw stillBusy("\(job) is still running on this project and may change it") }
        if project.liveEditOrigin != nil || project.subtitleDraft != nil || project.markerDraft != nil {
            throw stillBusy("the user is in the middle of an edit (a drag, or typing a subtitle or a marker note)")
        }
        guard project.linkageEnabled == entry.inputs.linkage else { throw stale("Linkage was switched since that read.") }
        // Equal, or equal as a project file keeps it: that form is made here, only when needed, never on every read.
        guard project.state == entry.after
            || ProjectVersionFiles.canonical(project.state).map({ $0 == ProjectVersionFiles.canonical(entry.after) }) == true else {
            throw stale("the project changed since that read.")
        }
    }

    private static func versionReason(_ reason: ProjectVersionStore.NotSaved) -> String {
        switch reason {
        case .untitled: return "the project has no file yet."
        case .empty: return "the timeline is empty."
        case .failed(let why): return why
        }
    }

    /// A job that lands on this project's timeline still running: generated subtitles, a translation, an upscale, a voice, a
    /// screen recording, a voice change, a motion page (the AI's), or the person's own subtitle generation or translation.
    static func landingJob(_ project: VideoEditProject) -> String? {
        let landing: Set<AIJobs.Kind> = [.subtitles, .translation, .upscale, .voiceover, .screenRecording, .voiceChange, .motion]
        if let job = AIJobs.shared.running.first(where: { $0.project == project.shortID && landing.contains($0.kind) }) {
            return "a \(job.kind.rawValue) job (\(job.id))"
        }
        if #available(macOS 26.0, *), TranscriptionTask.shared.isRunning,
           TranscriptionTask.shared.boundGeneration == project.documentGeneration { return "subtitle generation" }
        if #available(macOS 15.0, *), TranslationJobCoordinator.shared.isOwned(by: project.documentGeneration) { return "a translation" }
        return nil
    }

    static func stale(_ why: String) -> AIToolError {
        AIToolError("Nothing was applied: \(why) Read get_timeline changes=true again for a fresh list of fixes.",
                    details: ["status": "stale_revision", "retryable": true])
    }

    static func stillBusy(_ why: String) -> AIToolError {
        AIToolError("Nothing was applied: \(why). Read get_timeline changes=true again once it is done.",
                    details: ["status": "busy", "retryable": true])
    }

    // MARK: The answer

    static func result(_ outcome: Outcome) -> AIToolResult {
        var payload: [String: JSONValue] = ["revision": .string(outcome.revision), "fixed": .array(outcome.applied.map(json))]
        if !outcome.held.isEmpty { payload["held"] = .array(outcome.held.map(json)) }
        if let version = outcome.version { payload["before_fixes_version"] = .string(version) }
        if let note = outcome.versionNote { payload["version_note"] = .string(note) }
        payload["next_step"] = .string(outcome.applied.isEmpty
            ? "Nothing was applied: every fix was held (see held). Tell the user; fix by hand only what they ask for."
            : "Applied as one undo step (\(undoName)). Read get_timeline changes=true again, then tell the user what was fixed and the spots to watch.")
        return .ok(.object(payload), changed: !outcome.applied.isEmpty)
    }

    static func json<T: Encodable>(_ value: T) -> JSONValue {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value), var json = try? JSONValue.decode(data) else { return .null }
        if case .object(var object) = json {
            for key in ["at", "from", "to"] {
                if let number = object[key]?.doubleValue { object[key] = .number((number * 1000).rounded() / 1000) }
            }
            json = .object(object)
        }
        return json
    }
}
