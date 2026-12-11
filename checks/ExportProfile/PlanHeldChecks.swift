import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// What answers while the account is being checked (PlanChecks step 2, used at the launch and at Allow; PR #603 review round 3):
// - from memory, at once: an edit on a project, skycut_guide, get_status and get_settings (the plan says `checking: true`, the key
//   is unknown, every other field is answered);
// - every cloud call answers account_checking with retry_after 2, at once, and nothing happened: no request reached Sky Studio
//   (no quote, no send), the main window's project was not claimed, no round started, no window was brought forward;
// - export_video: a video is answered before its claim (no file); a sound-only export goes through and is delivered; a voice
//   download takes no check (a helper that stopped waiting: it reaches the call and downloads nothing);
// - set_settings changing the permission mode is a cloud call (the voice consent); the current mode sent again, alone, with a theme
//   or with a lower daily limit, goes through and writes the local settings (PR #603 review round 4).
@MainActor enum PlanHeld {
    /// The cloud calls, each with arguments that, let through, would go on to Sky Studio (generate_media to a real quote: the fake
    /// answers it). add_voiceover, upscale_clip and change_voice on the main window's project bring its editor forward and start a
    /// round when they run.
    static func cloudCalls(primary: VideoEditProject) -> [(MCPToolName, [String: JSONValue])] {
        let id = JSONValue.string(primary.shortID)
        return [
            (.addVoiceover, ["project": id, "lines": [["text": "Hello there."]], "voice": "gemini:Kore"]),
            (.upscaleClip, ["project": id, "clip_id": "c1"]),
            (.changeVoice, ["project": id, "clip_id": "c1", "voice": "gemini:Kore"]),
            (.generateMedia, ["project": id, "kind": "image", "prompt": "A lighthouse at dusk.", "quote_only": true]),
            (.listVoices, ["include": "mine"]),
            (.listCharacters, [:]),
            (.getCharacter, ["character_id": .string(PlanSkyStudio.characterID)]),
            (.manageCharacters, ["action": "create", "source_type": "prompt", "prompt": "A pilot in a red scarf."]),
            (.manageVoices, ["action": "rename", "voice": "voice_plan", "name": "Plan"]),
            (.craftCards, [:]),
            (.saveRecipe, ["name": "Plan check", "use_for": "Checks", "text": "# Plan check"]),
            (.setSettings, ["ai_access_mode": .string(AIAccessStore.shared.mode == .ask ? "full_access" : "ask_for_approval")])
        ]
    }

    /// An edit on `project`, skycut_guide, get_status and get_settings answer at once, from memory; the plan says it is being checked.
    static func localAnswers(_ label: String, project: VideoEditProject, session: String, require: (Bool, String) -> Void) async {
        let start = Date()
        let edit = await PlanRouter.call(.setText, ["project": .string(project.shortID), "text": .string("Plan \(label)")], session: session)
        let guide = await PlanRouter.call(.skycutGuide, ["topic": "rules"], session: session)
        let status = await PlanRouter.call(.getStatus, [:], session: session)
        let settings = await PlanRouter.call(.getSettings, [:], session: session)
        let quick = Date().timeIntervalSince(start) < 2
        require(quick && !edit.failed && !guide.failed && !status.failed && !settings.failed,
                "\(label): an edit, skycut_guide, get_status and get_settings answer at once while the account is being checked: "
                    + "\(edit.text.prefix(120)) / \(status.text.prefix(120)) (\(quick ? "at once" : "they waited"))")
        let plan = status.payload?["skycut_plan"]
        require(plan?["checking"] == true && plan?["retry_after"] == 2 && plan?["plan"] == nil && status.payload?["screen_recording"] != nil,
                "\(label): get_status says the plan is being checked (the plan unknown) and answers the rest: \(plan?.encodedString() ?? "none")")
        let studio = settings.payload?["sections"]?["sky_studio"]
        require(studio?["plan"]?["checking"] == true && studio?["api_key_configured"]?.isNull == true
                    && settings.payload?["sections"]?["general"] != nil && studio?["daily_ai_credit_limit"] != nil,
                "\(label): get_settings says the same (the key unknown) and answers every other setting: \(studio?.encodedString().prefix(300) ?? "none")")
    }

    /// set_settings with the current permission mode while the account is being checked: alone, with another theme, and with a
    /// lower daily limit, each goes through and writes what it asks (put back after); only a real mode change is a cloud call.
    static func localSettings(_ label: String, session: String, require: (Bool, String) -> Void) async {
        let theme = AppThemeStore.shared.theme, limit = SkyStudioSpendStore.shared.dailyLimit
        let mode = JSONValue.string(AIAccessStore.shared.mode.rawValue)
        let other: AppTheme = theme == .forest ? .classic : .forest
        let lower = max(0, limit - 1)
        let alone = await PlanRouter.call(.setSettings, ["ai_access_mode": mode], session: session)
        let themed = await PlanRouter.call(.setSettings, ["ai_access_mode": mode, "theme": .string(other.rawValue)], session: session)
        let themeWritten = AppThemeStore.shared.theme == other
        let lowered = await PlanRouter.call(.setSettings, ["ai_access_mode": mode, "daily_ai_credit_limit": .number(lower)], session: session)
        let limitWritten = SkyStudioSpendStore.shared.dailyLimit == lower
        AppThemeStore.shared.setTheme(theme)
        SkyStudioSpendStore.shared.setDailyLimit(limit)
        require(!alone.failed && !themed.failed && !lowered.failed && themeWritten && limitWritten
                    && [alone, themed, lowered].allSatisfy { $0.payload?["code"] == nil && $0.payload?["sections"] != nil },
                "\(label): set_settings re-sending the current permission mode goes through while the account is being checked, "
                    + "alone, with a theme and with a lower limit: \(alone.text.prefix(120)) / \(themed.text.prefix(120)) / \(lowered.text.prefix(120))")
    }

    /// Every cloud call answers account_checking with retry_after 2, at once; nothing asked, claimed, started or brought forward.
    static func cloudCallsAnswerChecking(_ label: String, primary: VideoEditProject, session: String,
                                         require: (Bool, String) -> Void) async {
        AISession.shared.setViewMode(.visible, for: primary)
        let sent = PlanSkyStudio.requests.count, owner = AIProjectSessions.shared.owner(of: primary)?.session
        let jobs = PlanRouter.jobCounter()
        let start = Date()
        var wrong: [String] = []
        for (tool, arguments) in cloudCalls(primary: primary) {
            let reply = await PlanRouter.call(tool, arguments, session: session)
            let payload = reply.payload
            if !(reply.failed && payload?["code"] == "account_checking" && payload?["retry_after"] == 2 && payload?["changed"] == false) {
                wrong.append("\(tool.rawValue): \(reply.text.prefix(160))")
            }
        }
        let quick = Date().timeIntervalSince(start) < 2
        require(wrong.isEmpty && quick, "\(label): every cloud call answers account_checking with retry_after 2 at once "
                    + "(\(quick ? "at once" : "they waited")): \(wrong)")
        require(PlanSkyStudio.since(sent).isEmpty && PlanRouter.jobCounter() == jobs + 1,
                "\(label): nothing was asked of Sky Studio (no quote, no send) and no job started: \(PlanSkyStudio.since(sent))")
        require(AIProjectSessions.shared.owner(of: primary)?.session == owner && AISession.shared.round(for: primary).phase == .idle,
                "\(label): the main window's project was not claimed and no round started")
        require(AISession.shared.claimFirstShow(of: primary, session: session), "\(label): no window was brought forward")
    }

    /// export_video while the account is being checked: a video answers account_checking before its claim and writes nothing; a
    /// sound-only export goes through and is delivered; a voice download takes no check.
    static func exports(_ label: String, root: URL, video: VideoEditProject, sound: VideoEditProject, session: String,
                        require: (Bool, String) -> Void) async {
        let videoPath = root.appendingPathComponent("plan-\(label)-video.mp4")
        let owner = AIProjectSessions.shared.owner(of: video)?.session, jobs = PlanRouter.jobCounter()
        let refused = await PlanRouter.call(.exportVideo, ["project": .string(video.shortID), "path": .string(videoPath.path),
                                                           "preset": "quick_review", "encoder": "software"], session: session)
        let noJob = PlanRouter.jobCounter() == jobs + 1
        let nothing = !FileManager.default.fileExists(atPath: videoPath.path)
            && !FileManager.default.fileExists(atPath: videoPath.deletingPathExtension().appendingPathExtension("m4a").path)
        require(refused.failed && refused.payload?["code"] == "account_checking" && nothing && noJob && !VideoEditExporter.shared.isExporting
                    && AIProjectSessions.shared.owner(of: video)?.session == owner,
                "\(label): a video export answers account_checking before it claims its project: no job, nothing written: \(refused.text.prefix(240))")
        let started = await PlanRouter.call(.exportVideo, ["project": .string(sound.shortID),
                                                           "path": .string(root.appendingPathComponent("plan-\(label)-sound.m4a").path),
                                                           "encoder": "software"], session: session)
        let finished = await PlanRouter.finished(started, session: session)
        var soundOnly = false
        if let path = finished?["path"]?.stringValue { soundOnly = await !PlanPixels.hasVideo(URL(fileURLWithPath: path)) }
        require(!started.failed && finished?["status"] == "done" && finished?["watermark"] == nil && soundOnly,
                "\(label): a sound-only export goes through while the account is being checked and is delivered as sound: "
                    + "\(started.text.prefix(200)) / \(finished?.encodedString().prefix(200) ?? "no job")")
        let download = await PlanRouter.call(.addVoiceover, ["download_voices": true], session: session, begins: false)
        require(download.text == PlanChecks.stoppedWaiting,
                "\(label): a voice download takes no check: it reaches the call (nothing downloaded): \(download.text.prefix(200))")
    }
}
