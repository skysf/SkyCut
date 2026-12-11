import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// AI editing on every plan (2026-12-11; docs/plans/2026-10-27-paid-plans-and-sky-studio-key.md items 39–45) and the account
// check (AIAccountStep; PR #603 review round 3: no AI call waits for the account), with real App objects (the router,
// SkyStudioAccount, the tools, export_video, the exporter):
// 0. the fakes first (PlanSkyStudio, PlanKeychain): every request SkyCut makes is counted, the keychain holds no key;
// 1. no key, the account not started: every MCP tool gets past the router to its own code (AIToolRouter.handle with a helper
//    that stopped waiting answers "the AI helper stopped waiting", which only `execute` says), except the paid tools that cannot
//    run without a key: their own missing-key error at the check, before any line, round or window (PlanLaunchChecks);
//    nothing reaches the network;
// 2. the launch (its keychain read held), then Allow (the key read, /me held), PlanLaunchChecks: while the account is being
//    checked, an edit, skycut_guide, get_status and get_settings answer from memory (`checking: true`, the plan and the key
//    unknown) and every cloud call answers account_checking with retry_after 2 at once, asking nothing, claiming nothing, starting
//    no round and bringing no window forward; a video export is answered before its claim, a sound-only one and a voice download
//    go through; no key found: nothing reaches the network, /me included; Pro answered: the reads answer and the quote that was
//    refused while checking really succeeds (the fake was able to answer all along);
// 3. exports (PlanExportChecks): the real snapshot at the project's line, the licence when the encode starts, pixels and answers;
//    an account being checked when the encode starts fails the job with no file and frees its name;
// 4. the other states and what stays as on main (PlanStateChecks): a refused key, Sky Studio unreachable while an answer is in
//    force, an answer that ran out, get_job's Character receipts, Stop and a replaced main-window project;
// 5. every licence (Pro, a trial, free, the Mac limit, run out, a refused key): every editing tool gets past the router; the
//    cloud calls answer by the account's state (account_checking while an answer that ran out is asked again, the real reason
//    for a refused key);
// 6. the account wrote nothing under the login home (isolateAccount: scratch defaults, this run's providers marker, no URL cache).
// Nothing leaves the Mac and the user's keychain is never read. Runs first in this binary, and leaves the account on a free
// answer valid for a day with the fake still answering (the other checks' exports carry the watermark, as before).
@MainActor enum PlanChecks {
    static let stoppedWaiting = "Not done: the AI helper stopped waiting for this call."
    /// The tools the account check answers for with no arguments (AIAccountStep.need; checks/sky-studio-wiring/ai-for-everyone.sh
    /// pins the same class; add_voiceover with no voice reads Sky Studio's standard voice).
    static let checked: Set<MCPToolName> = [.generateMedia, .upscaleClip, .changeVoice, .craftCards, .listVoices, .manageVoices,
                                           .listCharacters, .getCharacter, .manageCharacters, .saveRecipe, .addVoiceover]
    private static var accountDefaults: ScratchDefaults?
    private static var marker: URL?

    /// Main, before anything uses the account: its /me answer goes to scratch defaults and its providers marker to this run's
    /// folder (the App's marker is under the login home whatever HOME says: MCPBridge.realHomeDirectory).
    static func isolateAccount(root: URL) {
        // CFNetwork opens the shared URL cache's database under the login home's Library/Caches when the shared session starts,
        // whatever the fake's answers say: this run's folder instead, with no disk cache, before anything uses the session.
        URLCache.shared = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0, directory: root.appendingPathComponent("url-cache", isDirectory: true))
        let scratch = ScratchDefaults("exportprofilecheck-account")
        accountDefaults = scratch
        let marker = root.appendingPathComponent("account", isDirectory: true).appendingPathComponent("mcp-providers.json")
        Self.marker = marker
        SkyStudioAccount.sharedDefaults = scratch.defaults
        SkyStudioAccount.sharedProviderMarker = marker
    }

    /// Main, last thing: the account's scratch defaults go with their folder.
    static func removeScratch() {
        if let scratch = accountDefaults { scratch.remove() }
    }

    static func run(root: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        // The fakes before anything can ask: Sky Studio on a loopback address for the rest of this binary, no key in the keychain.
        PlanSkyStudio.install()
        setenv(SkyStudioAPI.baseEnvironmentKey, PlanSkyStudio.base, 1)
        PlanKeychain.store(false)
        await SkyStudioKey.cache.useReaderForChecks(PlanKeychain.read)
        require(!account.hasKey && account.license.basis == .noKey, "the check starts as a launch without a key: \(account.license)")
        require(Set(MCPToolName.allCases.filter { AIAccountStep.need($0, AIToolArguments([:])) != nil }) == checked,
                "the account check's class with no arguments is the one these checks expect")
        await everyToolGetsThrough("no key", require: require)
        await PlanLaunchChecks.noKeyPaidTools(project: project, require: require)
        require(PlanSkyStudio.requests.isEmpty, "no key, the account not started: nothing reached the network: \(PlanSkyStudio.requests)")

        let state = project.state
        var sound = state
        sound.mainHidden = true
        sound.audioTracks = [EditLane(clips: state.mainClips)]
        guard let background = PlanRouter.background(root: root, name: "plan-background", state: state),
              let soundOnly = PlanRouter.background(root: root, name: "plan-sound", state: sound) else {
            return require(false, "two background projects for the router checks: \(OpenProjects.shared.failure ?? "")")
        }
        defer {
            _ = OpenProjects.shared.close(background)
            _ = OpenProjects.shared.close(soundOnly)
        }
        await PlanLaunchChecks.launch(project: background, primary: project, require: require)
        await PlanLaunchChecks.allow(root: root, project: background, sound: soundOnly, primary: project, require: require)
        await everyToolGetsThrough("pro", require: require)
        await PlanExportChecks.run(root: root, video: state, sound: sound, require: require)
        await PlanStateChecks.run(root: root, primary: project, video: state, sound: sound, require: require)

        let states: [(String, PlanSkyStudio.Answer, (SkyCutLicense) -> Bool)] = [
            ("trial", .me(plan: "trial", watermark: true), { $0.basis == .server && $0.plan == .trial }),
            ("free", .me(plan: "free", watermark: true), { $0.basis == .server && $0.plan == .free && !$0.isMachineLimited }),
            ("machine-limited", .me(plan: "free", watermark: true, machineLimited: true), { $0.isMachineLimited }),
            ("expired", .me(plan: "pro", watermark: false, validFor: 1), { $0.basis == .expired }),
            ("not checked (key refused)", .refused, { $0.basis == .notChecked })
        ]
        for (name, answer, expected) in states {
            PlanSkyStudio.hold(false)
            PlanSkyStudio.answer = answer
            await account.refresh()
            if name == "expired" {
                // It ran out after it came; Sky Studio's next answer (held) is a fresh one: the calls find the ask on its way.
                try? await Task.sleep(for: .milliseconds(1_200))
                PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
                PlanSkyStudio.hold(true)
            }
            require(expected(account.license) && account.hasKey, "\(name): the account holds that licence: \(account.license)")
            let asked = PlanSkyStudio.meAsked
            await everyToolGetsThrough(name, require: require)
            if name.hasPrefix("not checked") {
                require(PlanSkyStudio.meAsked == asked, "a refused key: within the 5-minute backoff nothing asks /me again")
            } else if name == "expired" {
                // The ask runs in the background: it may reach Sky Studio just after the last call answered (a race under load).
                _ = await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }
                require(PlanSkyStudio.meAsked == asked + 1, "an answer that ran out: the cloud calls asked /me again once, in the background")
                PlanSkyStudio.hold(false)
            }
            await asksLanded()
        }
        // The rest of this binary exports on a free answer valid for a day: the watermark, as before.
        PlanSkyStudio.answer = .me(plan: "free", watermark: true)
        await account.refresh()
        require(account.license.basis == .server && account.exportsWithWatermark, "left on a free answer: \(account.license)")
        wroteNothingUnderTheLoginHome(require: require)
    }

    /// An ask a call started in the background (an answer that ran out) has landed, so the next refresh really asks.
    private static func asksLanded() async {
        try? await Task.sleep(for: .milliseconds(300))
        _ = await PlanRouter.until(seconds: 5) { !SkyStudioAccount.shared.checking }
    }

    /// Every tool, through the router's real entry, reaches `execute` (the first thing it does is ask `begin`). The cloud calls the
    /// account check answers for (`checked`) answer by the account's state instead: without a key the paid ones their own
    /// missing-key error; an answer that ran out account_checking (asked again in the background); a refused key the real reason.
    private static func everyToolGetsThrough(_ licence: String, require: (Bool, String) -> Void) async {
        var refused: [String] = []
        let account = SkyStudioAccount.shared
        for tool in MCPToolName.allCases {
            let request = MCPBridge.Request(tool: tool.rawValue, arguments: [:], client: "PlanCheck", session: "plan-check")
            let reply = PlanRouter.text(await AIToolRouter.shared.handle(request, begin: { false }).result)
            let fine: Bool
            if !checked.contains(tool) {
                fine = reply == stoppedWaiting
            } else if !account.hasKey {
                let missingKey = AIAccountStep.need(tool, AIToolArguments([:]))?.withoutKey
                fine = reply == (missingKey.map { PlanRouter.text(AIToolError($0).result(guide: tool)) } ?? stoppedWaiting)
            } else if account.license.basis == .expired {
                fine = (try? JSONValue.decode(Data(reply.utf8)))?["code"] == "account_checking"
            } else if account.license.basis == .notChecked {
                fine = reply.hasPrefix("Not done: Sky Studio did not accept the API key: This API key was revoked.")
                    && reply.contains("Nothing was done.")
            } else {
                fine = reply == stoppedWaiting
            }
            if !fine { refused.append("\(tool.rawValue): \(reply.prefix(200))") }
        }
        require(refused.isEmpty, "\(licence): all \(MCPToolName.allCases.count) tools get past the router to their own code, the cloud "
                    + "calls answer by the account's state: \(refused)")
    }

    /// The account's /me answer and providers marker stayed in this run's scratch places (isolateAccount): nothing under the login
    /// home's Library (the marker's App path, the check app's own preferences domain).
    private static func wroteNothingUnderTheLoginHome(require: (Bool, String) -> Void) {
        let identity = Bundle.main.bundleIdentifier ?? ""
        let loginMarker = MCPProviderMarker.url(bundleIdentifier: identity)
        require(marker.map { MCPProviderMarker.read(at: $0) == [.skystudio] } ?? false,
                "the account wrote its providers marker in this run's folder: \(marker?.path ?? "none")")
        require(!FileManager.default.fileExists(atPath: loginMarker.path), "nothing under the login home: \(loginMarker.path)")
        require(accountDefaults?.defaults.data(forKey: SkyStudioAccount.storedAnswerKey) != nil
                    && UserDefaults.standard.data(forKey: SkyStudioAccount.storedAnswerKey) == nil,
                "the account kept its /me answer in the scratch defaults, not in the check app's own domain")
        let caches = AppDataFolder.current.bases.caches?.appendingPathComponent(identity, isDirectory: true)
        require(caches.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true,
                "nothing under the login home's Library/Caches for this run (the URL cache included): \(caches?.path ?? "none")")
    }
}

/// Calls through the router's real entry, as the helper sends them, and their answers.
@MainActor enum PlanRouter {
    struct Reply {
        let text: String
        let payload: JSONValue?
        let failed: Bool
    }

    static func call(_ tool: MCPToolName, _ arguments: [String: JSONValue] = [:], session: String,
                     remembered: MCPBridge.ProjectStamp? = nil, begins: Bool = true, router: AIToolRouter? = nil) async -> Reply {
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(arguments), client: "PlanCheck",
                                        project: remembered, session: session)
        let result = await (router ?? AIToolRouter.shared).handle(request, begin: { begins }).result
        let text = text(result)
        return Reply(text: text, payload: try? JSONValue.decode(Data(text.utf8)), failed: result["isError"]?.boolValue ?? false)
    }

    static func text(_ result: JSONValue) -> String {
        result["content"]?.arrayValue?.first?["text"]?.stringValue ?? result.encodedString()
    }

    /// A background project (no window) with `state`, for calls that would bring the main window's editor forward.
    static func background(root: URL, name: String, state: TimelineState) -> VideoEditProject? {
        guard let project = OpenProjects.shared.newProject(savingAs: root.appendingPathComponent(name + ".skycut"), placement: .background)
        else { return nil }
        project.restoreTimeline(state)
        return project
    }

    /// The AI job counter now, read with a probe job finished at once: a call that started a job in between moves it by two.
    static func jobCounter() -> Int {
        let probe = AIJobs.shared.start(.export, progress: { nil }, cancel: {})
        AIJobs.shared.finish(probe, .cancelled)
        return Int(probe.id.split(separator: "-").last ?? "") ?? -1
    }

    static func until(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    /// Waits for an export job's end (at most 3 minutes) and returns get_job's answer for it.
    static func finished(_ reply: Reply, session: String) async -> JSONValue? {
        guard let id = reply.payload?["job_id"]?.stringValue, let job = AIJobs.shared.job(id) else { return nil }
        for _ in 0..<6 where job.status == .running { await AIJobs.shared.wait(for: job, seconds: 30) }
        return await call(.getJob, ["job_id": .string(id)], session: session).payload
    }
}
