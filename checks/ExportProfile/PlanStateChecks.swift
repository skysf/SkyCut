import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanChecks step 4: the account's other states, and what stays as on main (PR #603 review round 3):
// - a refused key (no answer in force, the last ask failed): a cloud call and a video export answer the real reason, not
//   account_checking, and within the 5-minute backoff nothing asks again; a sound-only export goes on;
// - Sky Studio unreachable while an answer is in force: that licence is used offline (the reads answer, the plan is said);
// - an answer that ran out: the next call that needs it starts an ask in the background and answers account_checking at once;
// - Sky Studio answering with an answer already run out when it arrives (three calls in a row): the first starts the ask, the next
//   two answer the failure's reason within the backoff, asking nothing more (PR #603 review round 4: never account_checking for ever);
// - get_job checks the account only for a Character receipt: being checked, the receipt answers account_checking and nothing is
//   restored, while another job id answers as before; ready, the receipt is restored (a create never sent: nothing is sent);
// - a Stop and a replaced main-window project behave as on main: main's sentences, nothing asked of Sky Studio or changed, a
//   paid voiceover included; another project's edit goes on.
@MainActor enum PlanStateChecks {
    static func run(root: URL, primary: VideoEditProject, video: TimelineState, sound: TimelineState, require: (Bool, String) -> Void) async {
        guard let pictures = PlanRouter.background(root: root, name: "plan-state-video", state: video),
              let voice = PlanRouter.background(root: root, name: "plan-state-sound", state: sound),
              let stopped = PlanRouter.background(root: root, name: "plan-state-stopped", state: video),
              let other = PlanRouter.background(root: root, name: "plan-state-other", state: video) else {
            return require(false, "four background projects for the state checks: \(OpenProjects.shared.failure ?? "")")
        }
        defer {
            for project in [pictures, voice, stopped, other] { _ = OpenProjects.shared.close(project) }
        }
        await refusedKey(root: root, pictures: pictures, voice: voice, require: require)
        await offline(require: require)
        await ranOut(require: require)
        await expiredOnArrival(require: require)
        await characterReceipt(root: root, require: require)
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        await stop(project: stopped, other: other, require: require)
        await swap(root: root, primary: primary, require: require)
    }

    private static func refusedKey(root: URL, pictures: VideoEditProject, voice: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, session = "plan-refused"
        await PlanExport.settle(.refused)
        require(account.aiReadiness() == .failed(.keyRejected("This API key was revoked.")), "a refused key: the check failed, for its reason")
        let asked = PlanSkyStudio.meAsked, sent = PlanSkyStudio.requests.count, jobs = PlanRouter.jobCounter()
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: session)
        let path = root.appendingPathComponent("plan-refused-video.mp4")
        let export = await PlanRouter.call(.exportVideo, PlanExport.arguments(root, "plan-refused-video", "quick_review", pictures), session: session)
        let reason = "Not done: Sky Studio did not accept the API key: This API key was revoked."
        require(voices.failed && voices.text.hasPrefix(reason) && export.failed && export.text.hasPrefix(reason)
                    && voices.payload?["code"] == nil && !FileManager.default.fileExists(atPath: path.path) && PlanRouter.jobCounter() == jobs + 1,
                "a refused key: a cloud call and a video export answer the real reason (not account_checking): \(voices.text.prefix(200))")
        require(PlanSkyStudio.meAsked == asked && PlanSkyStudio.since(sent).isEmpty, "within the backoff nothing asks Sky Studio again")
        let started = await PlanRouter.call(.exportVideo, PlanExport.arguments(root, "plan-refused-sound", "quick_review", voice), session: session)
        let outcome = await PlanExport.outcome(await PlanRouter.finished(started, session: session))
        require(outcome.status == "done" && !outcome.hasVideo, "a refused key: a sound-only export goes on: \(started.text.prefix(200))")
    }

    private static func offline(require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, session = "plan-offline"
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        await PlanExport.settle(.unreachable)
        require(account.license.plan == .pro && account.license.basis == .server && account.aiReadiness() == .ready,
                "Sky Studio unreachable while a Pro answer is in force: that licence is used: \(account.license), \(String(describing: account.problem))")
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: session)
        let status = await PlanRouter.call(.getStatus, [:], session: session)
        require(!voices.failed && status.payload?["skycut_plan"]?["plan"] == "pro" && status.payload?["skycut_plan"]?["checking"] == nil,
                "offline: the reads answer and get_status says the plan: \(voices.text.prefix(160))")
    }

    private static func ranOut(require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, session = "plan-ran-out"
        await PlanExport.settle(.me(plan: "pro", watermark: false, validFor: 1))
        try? await Task.sleep(for: .milliseconds(1_200))
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        let asked = PlanSkyStudio.meAsked
        let start = Date()
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: session)
        let quick = Date().timeIntervalSince(start) < 1
        let status = await PlanRouter.call(.getStatus, [:], session: session)
        let askedOnce = await PlanRouter.until(seconds: 2) { PlanSkyStudio.meAsked == asked + 1 }
        require(quick && voices.payload?["code"] == "account_checking" && status.payload?["skycut_plan"]?["checking"] == true && askedOnce,
                "an answer that ran out: the call starts one ask in the background and answers account_checking at once: \(voices.text.prefix(200))")
        PlanSkyStudio.hold(false)
        require(await PlanRouter.until(seconds: 5) { account.aiReadiness() == .ready }, "the ask lands: ready again")
    }

    /// The answer in force has run out and Sky Studio's next one has already run out when it arrives (valid_until before its own
    /// time): three calls in a row, each after the ask before it landed. The first starts the one ask (account_checking); the next
    /// two answer the failure's reason with no new request (the backoff), not account_checking again and again.
    private static func expiredOnArrival(require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, session = "plan-expired-on-arrival"
        await PlanExport.settle(.me(plan: "pro", watermark: false, validFor: 1))
        try? await Task.sleep(for: .milliseconds(1_200))
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false, validFor: -60)
        let asked = PlanSkyStudio.meAsked
        var replies: [PlanRouter.Reply] = []
        for _ in 0..<3 {
            replies.append(await PlanRouter.call(.listVoices, ["include": "mine"], session: session))
            _ = await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked && !account.checking }
        }
        let failures = replies.dropFirst().allSatisfy { $0.failed && $0.payload?["code"] == nil && $0.text.hasPrefix("Not done: ") }
        require(replies[0].payload?["code"] == "account_checking" && failures && PlanSkyStudio.meAsked == asked + 1
                    && account.problem == .unreachable(L10n("Sky Studio's answer had already run out when it arrived. Click Check Again in a few minutes.")),
                "an answer already run out when it arrives is a failure with the backoff: one ask, then its reason, not account_checking "
                    + "again (/me asked \(PlanSkyStudio.meAsked - asked) times): \(replies.map { $0.text.prefix(90) })")
        await PlanExport.settle(.me(plan: "pro", watermark: false))
    }

    /// get_job finds a Character receipt (a create never sent): being checked, account_checking and nothing restored; another job
    /// id answers as before; ready, restored without sending anything.
    private static func characterReceipt(root: URL, require: (Bool, String) -> Void) async {
        SkyStudioCharacterJobs.directoryForChecks = root.appendingPathComponent("character-receipts", isDirectory: true)
        defer { SkyStudioCharacterJobs.directoryForChecks = nil }
        let session = "plan-receipt", key = "plan-receipt-1"
        let fields: [String: JSONValue] = ["action": "create", "source_type": "prompt", "prompt": "A pilot in a red scarf.", "idempotency_key": .string(key)]
        let local = "character-" + SkyStudioReceiptFile.identifier(accountID: "plan-check", key: key)
        var request = SkyStudioJobRequest(kind: "image", model: "", idempotencyKey: key)
        request.nativeCharacter = .init(operation: .create, fields: ["source_type": "prompt", "prompt": "A pilot in a red scarf."])
        let record = SkyStudioCharacterReceipt(accountID: "plan-check", idempotencyKey: key,
                                               argumentsDigest: SkyStudioCharacterReceipt.arguments(AIToolArguments(.object(fields))),
                                               approvalIdentity: String(repeating: "b", count: 64), request: request, reservedCredits: 0,
                                               reservedDay: Date(), rejectionCode: "local_not_sent")
        do { try SkyStudioCharacterReceiptStore.write(record, directory: SkyStudioCharacterJobs.directory, creating: true) }
        catch { return require(false, "a Character receipt for the check: \(error)") }
        let ask = await PlanExport.checking()
        let held = await PlanRouter.call(.getJob, ["job_id": .string(local)], session: session)
        let unknown = await PlanRouter.call(.getJob, ["job_id": "export-plan-none"], session: session)
        require(held.payload?["code"] == "account_checking" && AIJobs.shared.job(local) == nil && unknown.failed && unknown.payload?["code"] == nil,
                "being checked: get_job with a Character receipt answers account_checking and restores nothing; another id answers as "
                    + "before: \(held.text.prefix(160)) / \(unknown.text.prefix(160))")
        await PlanExport.release(ask)
        let sent = PlanSkyStudio.requests.count
        let restored = await PlanRouter.call(.getJob, ["job_id": .string(local)], session: session)
        require(restored.payload?["code"] == nil && restored.payload?["job_id"]?.stringValue == local
                    && !PlanSkyStudio.since(sent).contains { $0.hasPrefix("POST") },
                "ready: get_job restores the receipt and sends nothing: \(restored.text.prefix(200)) / \(PlanSkyStudio.since(sent))")
    }

    /// Stop on a project, as on main: its next edit and a paid voiceover on it are refused with main's sentence (nothing asked of
    /// Sky Studio, nothing changed); another project's edit goes on.
    private static func stop(project: VideoEditProject, other: VideoEditProject, require: (Bool, String) -> Void) async {
        let session = "plan-stop", id = JSONValue.string(project.shortID)
        let first = await PlanRouter.call(.setText, ["project": id, "text": "Before Stop"], session: session)
        AISession.shared.round(for: project).stop()
        let before = project.state, sent = PlanSkyStudio.requests.count
        let edit = await PlanRouter.call(.setText, ["project": id, "text": "After Stop"], session: session)
        let voice = await PlanRouter.call(.addVoiceover, ["project": id, "lines": [["text": "Hello there."]], "voice": "gemini:Kore"],
                                          session: session)
        let stopped = "The user pressed Stop on project \(project.shortID) in SkyCut. Nothing was changed."
        require(!first.failed && edit.failed && edit.text.hasPrefix(stopped) && voice.failed && voice.text.hasPrefix(stopped),
                "a Stop refuses the project's next calls with main's sentence: \(edit.text.prefix(160)) / \(voice.text.prefix(160))")
        require(project.state == before && PlanSkyStudio.since(sent).isEmpty, "after a Stop nothing changed and nothing was asked")
        let elsewhere = await PlanRouter.call(.setText, ["project": .string(other.shortID), "text": "Elsewhere"], session: session)
        require(!elsewhere.failed, "another project's edit goes on: \(elsewhere.text.prefix(160))")
    }

    /// The main window's project replaced (the user opened another project there) after the session edited it: its next edit and
    /// export are refused with main's sentence; nothing is exported or changed.
    private static func swap(root: URL, primary: VideoEditProject, require: (Bool, String) -> Void) async {
        let session = "plan-swap", original = primary.state, originalURL = primary.documentURL
        AIProjectSessions.shared.own(primary, session: session, client: "PlanCheck")
        let token = AIProjectSessions.shared.stamp(primary).token
        primary.newProject()
        primary.documentURL = root.appendingPathComponent("plan-swapped.skycut")
        primary.restoreTimeline(original)
        require(AIProjectSessions.shared.stamp(primary).token != token, "the main window holds another project now")
        let path = root.appendingPathComponent("plan-swapped.mp4")
        let edit = await PlanRouter.call(.setText, ["text": "Swapped"], session: session)
        let export = await PlanRouter.call(.exportVideo, ["path": .string(path.path), "preset": "quick_review", "encoder": "software"],
                                           session: session)
        let replaced = "Not done: the user opened another project in SkyCut's main window"
        require(edit.failed && edit.text.hasPrefix(replaced) && export.failed && export.text.hasPrefix(replaced)
                    && !FileManager.default.fileExists(atPath: path.path) && primary.state == original,
                "a replaced main-window project refuses the session's edit and export with main's sentence: \(export.text.prefix(200))")
        primary.newProject()
        primary.documentURL = originalURL
        primary.restoreTimeline(original)
        primary.effectiveUndoManager?.removeAllActions()
    }
}
