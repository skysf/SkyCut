import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanChecks step 3b: what a call arrived for, checked after its waits (AICallArrival, PR #603 review round 2), and the
// branches that need nothing from the account. Each held call waits in the account step for /me (an answer that ran out, the
// next one held by the fake), then the change, then the answer lands:
// - the main window's project replaced while nobody claimed it: a paid voiceover, export_video and quick_review are refused;
// - the session's project closed while it keeps another: the same three are refused, nothing lands in the other one;
// - a Stop older than the quiet window (shortened to 0.3 s instead of 10 s): a voiceover and quick_review are refused;
// in every case Sky Studio is asked nothing but /me (no catalogue, quote or job), nothing lands, no file is written.
// - add_voiceover(download_voices) and a sound-only export_video take no account step: they reach the call at once while a
//   video export waits (with a helper that stopped waiting: nothing is downloaded or exported);
// - manage_characters' two restores (resume, and an idempotency key with a receipt) never wait for the account inside the
//   session's line: an answer that ran out while they queued asks Sky Studio nothing.
@MainActor enum PlanArrivalChecks {
    static func run(root: URL, primary: VideoEditProject, require: (Bool, String) -> Void) async {
        let video = primary.state
        await branchesThatAskNoOne(root: root, video: video, require: require)
        for kind in Kind.allCases { await mainWindowReplaced(kind, root: root, primary: primary, require: require) }
        for kind in Kind.allCases { await projectClosed(kind, root: root, video: video, require: require) }
        let quiet = AISession.stopQuietSeconds
        AISession.stopQuietSeconds = 0.3
        for kind in [Kind.voiceover, .quickReview] { await stopLongAgo(kind, root: root, video: video, require: require) }
        AISession.stopQuietSeconds = quiet
        await characterRestores(root: root, require: require)
    }

    enum Kind: String, CaseIterable {
        case voiceover, export, quickReview = "quick_review"

        var tool: MCPToolName { self == .voiceover ? .addVoiceover : .exportVideo }

        @MainActor func arguments(_ root: URL, _ scenario: String, project: VideoEditProject? = nil) -> [String: JSONValue] {
            var arguments: [String: JSONValue]
            switch self {
            case .voiceover: arguments = ["lines": [["text": "Hello there."]], "voice": "gemini:Kore"]
            case .export: arguments = ["path": .string(file(root, scenario).path), "encoder": "software"]
            case .quickReview: arguments = ["path": .string(file(root, scenario).path), "preset": "quick_review", "encoder": "software"]
            }
            if let project { arguments["project"] = .string(project.shortID) }
            return arguments
        }

        /// Each scenario's own file, so one that did export never makes another look as if it did.
        func file(_ root: URL, _ scenario: String) -> URL { root.appendingPathComponent("plan-\(scenario)-\(rawValue).mp4") }
    }

    /// An answer that has run out and Sky Studio holding the next one: a call that needs the plan waits in the account step.
    private static func holdTheAccount() async -> Int {
        PlanSkyStudio.hold(false)
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false, validFor: 1)
        await SkyStudioAccount.shared.refresh()
        try? await Task.sleep(for: .milliseconds(1_100))
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        return PlanSkyStudio.meAsked
    }

    /// Sends `kind`, waits until it asked /me in the account step, does `change`, lets Sky Studio answer: the call's answer.
    private static func held(_ kind: Kind, root: URL, scenario: String, project: VideoEditProject? = nil, session: String,
                             change: () async -> Void) async -> (PlanRouter.Reply, waited: Bool) {
        let asked = await holdTheAccount()
        let arguments = kind.arguments(root, scenario, project: project)
        let call = Task { @MainActor in await PlanRouter.call(kind.tool, arguments, session: session) }
        let waited = await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }
        await change()
        PlanSkyStudio.hold(false)
        return (await call.value, waited)
    }

    /// Nothing of `kind` happened: no request to Sky Studio but /me, no file, no export running.
    private static func nothingDone(_ kind: Kind, root: URL, scenario: String, others: Int) -> Bool {
        PlanSkyStudio.others.count == others && !FileManager.default.fileExists(atPath: kind.file(root, scenario).path)
            && !VideoEditExporter.shared.isExporting
    }

    private static func mainWindowReplaced(_ kind: Kind, root: URL, primary: VideoEditProject, require: (Bool, String) -> Void) async {
        let original = primary.state, originalURL = primary.documentURL
        AIProjectSessions.shared.release(primary)
        let others = PlanSkyStudio.others.count
        let (answer, waited) = await held(kind, root: root, scenario: "replaced", session: "plan-unclaimed-\(kind.rawValue)") {
            primary.newProject()
            primary.documentURL = root.appendingPathComponent("plan-replaced-\(kind.rawValue).skycut")
            primary.restoreTimeline(original)
        }
        require(waited && answer.failed && answer.text.contains("another project was opened in"),
                "\(kind.rawValue): the main window's project replaced while the call waited (nobody's): refused: \(answer.text.prefix(240))")
        require(nothingDone(kind, root: root, scenario: "replaced", others: others) && primary.state == original
                    && AIProjectSessions.shared.owner(of: primary) == nil,
                "\(kind.rawValue): nothing asked, written or landed in the new project, and it was not claimed: \(PlanSkyStudio.others.dropFirst(others))")
        primary.newProject()
        primary.documentURL = originalURL
        primary.restoreTimeline(original)
        primary.effectiveUndoManager?.removeAllActions()
    }

    private static func projectClosed(_ kind: Kind, root: URL, video: TimelineState, require: (Bool, String) -> Void) async {
        let session = "plan-closing-\(kind.rawValue)"
        guard let kept = PlanRouter.background(root: root, name: "plan-kept-\(kind.rawValue)", state: video),
              let closing = PlanRouter.background(root: root, name: "plan-closing-\(kind.rawValue)", state: video) else {
            return require(false, "\(kind.rawValue): two background projects: \(OpenProjects.shared.failure ?? "")")
        }
        defer { _ = OpenProjects.shared.close(kept) }
        AIProjectSessions.shared.own(kept, session: session, client: "PlanCheck")
        AIProjectSessions.shared.own(closing, session: session, client: "PlanCheck")
        let others = PlanSkyStudio.others.count, before = kept.state
        var closed: PlanRouter.Reply?
        let (answer, waited) = await held(kind, root: root, scenario: "closed", session: session) {
            closed = await PlanRouter.call(.closeProject, ["project": .string(closing.shortID)], session: session)
        }
        require(closed?.failed == false && OpenProjects.shared.project(shortID: closing.shortID) == nil,
                "\(kind.rawValue): close_project closed the session's project: \(closed?.text.prefix(200) ?? "")")
        require(waited && answer.failed && answer.text.contains("was closed while it waited"),
                "\(kind.rawValue): the session's project closed while the call waited: refused: \(answer.text.prefix(240))")
        require(nothingDone(kind, root: root, scenario: "closed", others: others) && kept.state == before,
                "\(kind.rawValue): nothing asked, written or landed in the session's other project: \(PlanSkyStudio.others.dropFirst(others))")
    }

    private static func stopLongAgo(_ kind: Kind, root: URL, video: TimelineState, require: (Bool, String) -> Void) async {
        guard let project = PlanRouter.background(root: root, name: "plan-stop-late-\(kind.rawValue)", state: video) else {
            return require(false, "\(kind.rawValue): a background project: \(OpenProjects.shared.failure ?? "")")
        }
        defer { _ = OpenProjects.shared.close(project) }
        let others = PlanSkyStudio.others.count, before = project.state
        let (answer, waited) = await held(kind, root: root, scenario: "stop-late", project: project, session: "plan-stop-late-\(kind.rawValue)") {
            AISession.shared.round(for: project).stop()
            try? await Task.sleep(for: .milliseconds(600))
        }
        require(waited && answer.failed && answer.text.contains("pressed Stop"),
                "\(kind.rawValue): a Stop older than the quiet window, pressed while the call waited: refused: \(answer.text.prefix(240))")
        require(nothingDone(kind, root: root, scenario: "stop-late", others: others) && project.state == before,
                "\(kind.rawValue): no job, quote, landing or file after that Stop: \(PlanSkyStudio.others.dropFirst(others))")
    }

    /// While a call that needs the plan waits (a video export held in the account step), a voice download and a sound-only export
    /// reach the call at once: they ask no one. A helper that stopped waiting keeps all three from doing anything.
    private static func branchesThatAskNoOne(root: URL, video: TimelineState, require: (Bool, String) -> Void) async {
        var sound = video
        sound.mainHidden = true
        sound.audioTracks = [EditLane(clips: video.mainClips)]
        guard let pictures = PlanRouter.background(root: root, name: "plan-branch-video", state: video),
              let soundOnly = PlanRouter.background(root: root, name: "plan-branch-sound", state: sound) else {
            return require(false, "two background projects: \(OpenProjects.shared.failure ?? "")")
        }
        defer {
            _ = OpenProjects.shared.close(pictures)
            _ = OpenProjects.shared.close(soundOnly)
        }
        let asked = await holdTheAccount()
        let waiting = Task { @MainActor in
            await PlanRouter.call(.exportVideo, Kind.export.arguments(root, "branch-video", project: pictures), session: "plan-branch", begins: false)
        }
        let done = await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }
        let start = Date()
        let download = await PlanRouter.call(.addVoiceover, ["download_voices": true], session: "plan-branch", begins: false)
        let audio = await PlanRouter.call(.exportVideo, Kind.export.arguments(root, "branch-sound", project: soundOnly),
                                          session: "plan-branch-sound", begins: false)
        let quick = Date().timeIntervalSince(start) < 2
        PlanSkyStudio.hold(false)
        let video = await waiting.value
        require(done && quick && download.text == PlanChecks.stoppedWaiting && audio.text == PlanChecks.stoppedWaiting
                    && video.text == PlanChecks.stoppedWaiting,
                "download_voices and a sound-only export_video reach the call at once while a video export waits for /me: "
                    + "\(download.text.prefix(120)) / \(audio.text.prefix(120)) (\(quick ? "at once" : "they waited"))")
    }

    /// manage_characters' restores (resume, and a known idempotency key) queued behind another call of the session while the
    /// answer runs out: they take the account step before the line and do not wait again inside it (only get_job's receipt
    /// path does), so Sky Studio is asked nothing when their turn comes.
    private static func characterRestores(root: URL, require: (Bool, String) -> Void) async {
        SkyStudioCharacterJobs.directoryForChecks = root.appendingPathComponent("character-receipts", isDirectory: true)
        let session = "plan-characters"
        for (branch, arguments) in [("resume", restoreArguments(resume: true)), ("idempotency_key", restoreArguments(resume: false))] {
            do {
                try receipt(for: arguments)
            } catch {
                require(false, "\(branch): a Character receipt for the check: \(error)")
                continue
            }
            let lines = AICallLines()
            let router = AIToolRouter(lines: lines)
            let held = lines.join(["session:" + session], tool: "hold", session: session, client: "PlanCheck")
            await lines.waitForTurn(held)
            PlanSkyStudio.hold(false)
            PlanSkyStudio.answer = .me(plan: "pro", watermark: false, validFor: 1)
            await SkyStudioAccount.shared.refresh()
            var answered = false
            let call = Task { @MainActor in
                defer { answered = true }
                return await PlanRouter.call(.manageCharacters, arguments.call, session: session, router: router)
            }
            try? await Task.sleep(for: .milliseconds(1_200))
            PlanSkyStudio.hold(true)
            let asked = PlanSkyStudio.meAsked
            held.letGo()
            let quick = await PlanRouter.until(seconds: 2) { answered }
            let askedAgain = PlanSkyStudio.meAsked > asked
            PlanSkyStudio.hold(false)
            let answer = await call.value
            require(quick && !askedAgain && answer.payload?["status"] == "started",
                    "manage_characters \(branch): the restore asks nothing in the session's line (\(quick ? "answered" : "waited"), "
                        + "/me asked again: \(askedAgain)): \(answer.text.prefix(200))")
        }
    }

    struct RestoreArguments {
        let call: [String: JSONValue]
        let key: String
        let digest: String
    }

    private static func restoreArguments(resume: Bool) -> RestoreArguments {
        let key = resume ? "plan-resume-1" : "plan-prior-1"
        let fields: [String: JSONValue] = ["action": "create", "source_type": "prompt", "prompt": "A pilot in a red scarf."]
        var call = fields
        call["idempotency_key"] = .string(key)
        let digest = SkyStudioCharacterReceipt.arguments(AIToolArguments(.object(call)))
        if resume {
            let local = "character-" + SkyStudioReceiptFile.identifier(accountID: "plan-check", key: key)
            return RestoreArguments(call: ["action": "create", "resume": .string(local)], key: key, digest: digest)
        }
        return RestoreArguments(call: call, key: key, digest: digest)
    }

    /// A receipt of a create that was never sent (`local_not_sent`): restoring it finishes at once and asks nothing.
    private static func receipt(for arguments: RestoreArguments) throws {
        var request = SkyStudioJobRequest(kind: "image", model: "", idempotencyKey: arguments.key)
        request.nativeCharacter = .init(operation: .create, fields: ["source_type": "prompt", "prompt": "A pilot in a red scarf."])
        let record = SkyStudioCharacterReceipt(accountID: "plan-check", idempotencyKey: arguments.key, argumentsDigest: arguments.digest,
                                               approvalIdentity: String(repeating: "b", count: 64), request: request, reservedCredits: 0,
                                               reservedDay: Date(), rejectionCode: "local_not_sent")
        try SkyStudioCharacterReceiptStore.write(record, directory: SkyStudioCharacterJobs.directory, creating: true)
    }
}
