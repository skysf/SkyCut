import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanChecks steps 1 and 2: no key, the launch and Allow (see PlanChecks for the whole order).
@MainActor enum PlanLaunchChecks {
    /// No key, the main window's project in visible mode: upscale_clip and change_voice answer their own missing-key error at the
    /// account check, before a line, a round or the editor: nothing is brought forward, no round starts.
    static func noKeyPaidTools(project: VideoEditProject, require: (Bool, String) -> Void) async {
        let session = "plan-no-key"
        AISession.shared.setViewMode(.visible, for: project)
        for (tool, arguments) in [(MCPToolName.upscaleClip, ["clip_id": "c1"]), (.changeVoice, ["clip_id": "c1", "voice": "gemini:Kore"])] {
            let reply = await PlanRouter.call(tool, arguments.mapValues(JSONValue.string), session: session)
            let own = PlanRouter.text(AIToolError(SkyStudioJobKey.Problem.noKey.message).result(guide: tool))
            require(reply.failed && reply.text == own, "\(tool.rawValue) without a key answers its own missing-key error: \(reply.text.prefix(300))")
        }
        require(AISession.shared.round(for: project).phase == .idle && AIProjectSessions.shared.owner(of: project)?.session != session,
                "no round started and nothing claimed the project for a call answered at the account check")
        require(AISession.shared.claimFirstShow(of: project, session: session),
                "nothing was brought forward: the editor's first show for this session is still unclaimed")
    }

    /// The launch with the keychain's first read held: the account is being checked (PlanHeld: local answers, account_checking).
    /// The read finds no key: the paid tools answer their own missing-key error, and nothing reaches the network, /me included.
    static func launch(project: VideoEditProject, primary: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        // The font catalogue loaded first (a cold scan takes seconds and export_video waits for it).
        FontCatalogStore.shared.loadIfNeeded()
        require(await PlanRouter.until(seconds: 90) { !FontCatalogStore.shared.isLoading }, "the font catalogue loads")
        let session = "plan-launch"
        PlanKeychain.hold(true)
        account.start()
        require(await PlanRouter.until(seconds: 2) { PlanKeychain.reads > 0 }, "the launch reads the keychain (held)")
        require(account.aiReadiness() == .checking, "launch: while its keychain read is out, the account is being checked")
        // Both within the key cache's 3 s, so the launch's read itself is never answered `.slow`.
        await PlanHeld.localAnswers("launch", project: project, session: session, require: require)
        await PlanHeld.cloudCallsAnswerChecking("launch", primary: primary, session: "plan-launch-cloud", require: require)
        PlanKeychain.hold(false)
        require(await PlanRouter.until(seconds: 5) { account.aiReadiness() == .ready } && !account.hasKey && account.license.basis == .noKey,
                "the launch finds no key: the account is ready, free: \(account.license)")
        let paid = await PlanRouter.call(.generateMedia, ["project": .string(project.shortID), "kind": "image", "prompt": "A lighthouse.",
                                                          "quote_only": true], session: session)
        let own = PlanRouter.text(AIToolError(SkyStudioJobKey.Problem.noKey.message).result(guide: .generateMedia))
        let voices = await PlanRouter.call(.listVoices, ["include": "all"], session: session)
        require(paid.text == own && voices.payload?["code"] == nil, "no key: a paid tool answers its own missing-key error, list_voices "
                    + "answers from this Mac: \(paid.text.prefix(160)) / \(voices.text.prefix(160))")
        require(PlanSkyStudio.requests.isEmpty, "no key: nothing reached the network, /me included: \(PlanSkyStudio.requests)")
    }

    /// Allow (the user's click) reads the key and asks /me, held: the account is being checked (PlanHeld, exports included). Sky
    /// Studio answers Pro: the reads answer, and the quote that was refused while checking really succeeds (the positive control:
    /// nothing was asked before because the account was being checked, not because the fake could not answer); no paid send.
    static func allow(root: URL, project: VideoEditProject, sound: VideoEditProject, primary: VideoEditProject,
                      require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        let session = "plan-launch"  // the launch's session: it owns `project` since its edit
        PlanKeychain.store(true)
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        let allowing = Task { @MainActor in await account.allowKeychain() }
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > 0 }, "Allow reads the key and asks /me (held)")
        require(account.hasKey && account.aiReadiness() == .checking, "allow: while /me is out, the account is being checked")
        await PlanHeld.localAnswers("allow", project: project, session: session, require: require)
        await PlanHeld.cloudCallsAnswerChecking("allow", primary: primary, session: "plan-allow-cloud", require: require)
        await PlanHeld.localSettings("allow", session: session, require: require)
        await PlanHeld.exports("allow", root: root, video: project, sound: sound, session: session, require: require)
        PlanSkyStudio.hold(false)
        await allowing.value
        require(account.aiReadiness() == .ready && account.license.plan == .pro, "Sky Studio answered Pro: the account is ready: \(account.license)")

        let before = PlanSkyStudio.requests.count
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: session)
        let character = await PlanRouter.call(.getCharacter, ["character_id": .string(PlanSkyStudio.characterID)], session: session)
        let quote = await PlanRouter.call(.generateMedia, ["project": .string(project.shortID), "kind": "image",
                                                           "prompt": "A lighthouse at dusk.", "quote_only": true], session: session)
        require(!voices.failed && voices.payload?["mine"] != nil, "list_voices answers once the account is ready: \(voices.text.prefix(300))")
        require(!character.failed && character.payload?["character"]?["id"]?.stringValue == PlanSkyStudio.characterID,
                "get_character answers once the account is ready: \(character.text.prefix(300))")
        let asked = PlanSkyStudio.since(before)
        require(!quote.failed && quote.payload?["status"] == "quoted" && quote.payload?["credits"] == 8 && quote.payload?["charged"] == false
                    && asked.contains("GET /models") && asked.contains("POST /quote") && !asked.contains { $0.hasPrefix("POST /jobs") },
                "ready: the same generate_media quote really reaches Sky Studio's price, and nothing is sent: \(quote.text.prefix(240)) / \(asked)")
        let status = await PlanRouter.call(.getStatus, [:], session: session)
        let settings = await PlanRouter.call(.getSettings, ["section": "sky_studio"], session: session)
        require(status.payload?["skycut_plan"]?["plan"] == "pro" && status.payload?["skycut_plan"]?["checking"] == nil
                    && settings.payload?["sections"]?["sky_studio"]?["api_key_configured"] == true,
                "ready: get_status and get_settings say the plan and the key: \(status.payload?["skycut_plan"]?.encodedString() ?? "none")")
    }
}
