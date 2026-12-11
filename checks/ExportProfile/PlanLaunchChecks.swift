import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanChecks steps 1 and 2: no key, and the launch (see PlanChecks for the whole order).
@MainActor enum PlanLaunchChecks {
    /// No key, the main window's project in visible mode: upscale_clip and change_voice answer their own missing-key error from
    /// the account step, before a line, a round or the editor: nothing is brought forward, no round starts.
    static func noKeyPaidTools(project: VideoEditProject, require: (Bool, String) -> Void) async {
        let session = "plan-no-key"
        AISession.shared.setViewMode(.visible, for: project)
        for (tool, arguments) in [(MCPToolName.upscaleClip, ["clip_id": "c1"]), (.changeVoice, ["clip_id": "c1", "voice": "gemini:Kore"])] {
            let reply = await PlanRouter.call(tool, arguments.mapValues(JSONValue.string), session: session)
            let own = PlanRouter.text(AIToolError(SkyStudioJobKey.Problem.noKey.message).result(guide: tool))
            require(reply.failed && reply.text == own, "\(tool.rawValue) without a key answers its own missing-key error: \(reply.text.prefix(300))")
        }
        require(AISession.shared.round(for: project).phase == .idle && AIProjectSessions.shared.owner(of: project)?.session != session,
                "no round started and nothing claimed the project for a call answered in the account step")
        require(AISession.shared.claimFirstShow(of: project, session: session),
                "nothing was brought forward: the editor's first show for this session is still unclaimed")
    }

    /// The launch with the keychain's first read and Sky Studio's /me (Pro) both held. list_voices, get_character and the first
    /// export_video wait in the account step; an ordinary edit on the export's project (set_text) and skycut_guide answer
    /// meanwhile; the key read lands (still waiting: /me), then /me: the reads succeed and the export has no watermark (its start
    /// and finish answers say none, and the exporter drew none).
    static func launch(root: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        let exporter = VideoEditExporter.shared
        // The font catalogue loaded first (a cold scan takes seconds and export_video waits for it): an export that does not wait
        // for the account reaches its watermark decision at once (reverse check).
        FontCatalogStore.shared.loadIfNeeded()
        require(await PlanRouter.until(seconds: 90) { !FontCatalogStore.shared.isLoading }, "the font catalogue loads")
        let session = "plan-launch", id = JSONValue.string(project.shortID)
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        PlanKeychain.hold(true)
        account.start()
        require(await PlanRouter.until(seconds: 5) { PlanKeychain.reads > 0 }, "the launch reads the keychain (held)")
        let done = Done()
        let voices = Task { @MainActor in defer { done.voices = true }; return await PlanRouter.call(.listVoices, ["include": "mine"], session: session) }
        let character = Task { @MainActor in
            defer { done.character = true }
            return await PlanRouter.call(.getCharacter, ["character_id": .string(PlanSkyStudio.characterID)], session: session)
        }
        let path = root.appendingPathComponent("plan-launch-export.mp4")
        let export = Task { @MainActor in
            defer { done.export = true }
            return await PlanRouter.call(.exportVideo, ["project": id, "path": .string(path.path), "preset": "quick_review", "encoder": "software"],
                                         session: session)
        }
        // The three are on their way first (an export waiting inside its project's line would hold the edit behind it), then the
        // edit and the guide must answer within 2 s while the keychain read is still held (under the cache's 3 s, so the launch's
        // read itself is not answered `.slow`).
        try? await Task.sleep(for: .milliseconds(300))
        let edit = Task { @MainActor in defer { done.edit = true }; return await PlanRouter.call(.setText, ["project": id, "text": "Plan"], session: session) }
        let guide = Task { @MainActor in defer { done.guide = true }; return await PlanRouter.call(.skycutGuide, ["topic": "rules"], session: session) }
        let answered = await PlanRouter.until(seconds: 2) { done.edit && done.guide }
        require(answered && !done.voices && !done.character && !done.export,
                "while the launch reads the keychain, an edit on the export's project and skycut_guide answer; list_voices, "
                    + "get_character and export_video wait (\(done))")
        if answered {
            let (edited, guided) = (await edit.value, await guide.value)
            require(!edited.failed && !guided.failed, "the edit and the guide succeed: \(edited.text.prefix(160)) / \(guided.failed)")
        }
        require(!exporter.isExporting, "the first export waits in the account step: nothing is exported yet")
        PlanKeychain.hold(false)
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > 0 }, "the key read lands and the launch asks /me (held)")
        try? await Task.sleep(for: .milliseconds(300))
        require(!done.voices && !done.character && !done.export, "the calls still wait for the plan (/me held): \(done)")
        PlanSkyStudio.hold(false)
        let listed = await voices.value, read = await character.value, started = await export.value
        require(!listed.failed && listed.payload?["mine"] != nil, "list_voices answers once the key is read (never .slow): \(listed.text.prefix(300))")
        require(!read.failed && read.payload?["character"]?["id"]?.stringValue == PlanSkyStudio.characterID,
                "get_character answers once the key is read: \(read.text.prefix(300))")
        require(!started.failed && started.payload?["watermark"] == nil && account.license.plan == .pro,
                "the first export after launch is decided on the settled Pro licence: \(started.text.prefix(300)), \(account.license)")
        let finished = await PlanRouter.finished(started, session: session)
        require(finished?["status"] == "done" && finished?["watermark"] == nil && !exporter.watermarked,
                "the first export finishes without the watermark, as its answers say: \(finished?.encodedString().prefix(300) ?? "no job")")
    }

    /// Which of the waiting calls answered.
    @MainActor final class Done: CustomStringConvertible {
        var voices = false
        var character = false
        var export = false
        var edit = false
        var guide = false
        var description: String {
            "list_voices \(voices), get_character \(character), export_video \(export), set_text \(edit), skycut_guide \(guide)"
        }
    }
}
