import Foundation
import SrtFlowMCPKit

// MARK: - The account step: what an AI call needs from the Sky Studio account, prepared before it takes a line
//
// What this owns (2026-12-11, PR #603 review round 1): which AI calls read the licence, the key or /me (`need`, the whole class),
// and preparing that for them in the router (AIToolRouter.handleRequest), right after the argument check and before the call
// joins a project or session line, is checked against Stop, starts a round or brings the editor forward. A Stop pressed, or the
// project replaced in the main window, while a call waits here refuses it there as any other call, before a quote, a reservation,
// a job or a landing. The wait is bounded (SkyStudioAPI.requestTimeout), joins the launch's silent keychain read (a read next to
// it would answer `.slow`), never shows a keychain dialog and holds up nothing else: ordinary edits, reads and skycut_guide take
// no step. The tools then read the account as it is and never wait for it inside their line; get_job's Character receipts are
// the one path that waits later (`prepareAccount`: the job's account is known only from its receipt).
// A video export also waits for an ask already on its way while the answer in force still says watermark (a Pro bought since).
// A paid tool that cannot run without a key answers its own missing-key error here, before any window moves.
// The plan never refuses a call here: every plan runs every tool (checks/sky-studio-wiring/ai-for-everyone.sh pins both).
// Not this file: the rules (SkyCutGates), asking Sky Studio and the keychain (SkyStudioAccount), the tools.

@MainActor
enum AIAccountStep {
    /// What one call needs from the account.
    struct Need: Equatable {
        /// A settled licence and /me: asked first when there is a key but no answer in force.
        var licence = false
        /// The key, read after the launch's look at the keychain.
        var key = false
        /// A video export: an ask on its way waited for while the answer in force says watermark.
        var exportWatermark = false
        /// The tool's own answer without a key: a paid tool that cannot run without one.
        var withoutKey: String?

        var isEmpty: Bool { !licence && !key && !exportWatermark && withoutKey == nil }
    }

    /// The class (swept 2026-12-11): every tool whose code reads the licence, the key or /me, by the branch the call takes
    /// (`project`: the one it addresses, AICallArrival). Exhaustive on purpose: a new tool does not compile until it is placed here.
    static func need(_ tool: MCPToolName, _ args: AIToolArguments, project: VideoEditProject? = nil) -> Need {
        switch tool {
        // skycut_plan and Sky Studio's models (get_status); the plan in every section (set_settings' answer) and the voice
        // standing consent with the key (its ai_access_mode).
        case .getStatus, .setSettings:
            return Need(licence: true, key: true)
        case .getSettings:
            let section = (try? args.string("section")) ?? "all"
            return Need(licence: section == "all" || section == SettingsCategory.skyStudio.rawValue)
        // Sky Studio's styles and craft cards: the licence's `recipes`, fetched with the key; save_recipe lists them by name.
        case .recipes, .craftCards:
            return Need(licence: true, key: true)
        case .saveRecipe:
            return Need(key: true)
        // The watermark is decided from the licence when the export starts; a sound-only export has none to decide.
        case .exportVideo:
            guard let project, !VideoEditExportGraph.isAudioOnly(project.stateForExport(selectionOnly: false)) else { return Need() }
            return Need(licence: true, exportWatermark: true)
        // Paid, and nothing to do without a key.
        case .generateMedia, .upscaleClip, .changeVoice:
            return Need(licence: true, key: true, withoutKey: SkyStudioJobKey.Problem.noKey.message)
        // The user's Sky Studio voice library and characters: the key, and the account (/me) they belong to.
        case .listVoices, .manageVoices, .listCharacters, .getCharacter, .manageCharacters:
            return Need(licence: true, key: true)
        case .addVoiceover:
            // Installing this Mac's own voices (download_voices) asks no one. A recovery, or any voice but a Kokoro one by name,
            // asks Sky Studio when there is a key (without one, a stand-in on this Mac); a library voice has no stand-in.
            if (try? args.bool("download_voices")) == true { return Need() }
            if args.has("resume") { return Need(licence: true, key: true) }
            switch SkyStudioVoicePick.ask(try? args.string("voice")) {
            case nil: return Need()
            case .library(let id)?: return Need(licence: true, key: true, withoutKey: AIVoiceoverInput.libraryNeedsKey(id))
            case _?: return Need(licence: true, key: true)
            }
        // Nothing from the account (get_job's Character receipts wait in prepareAccount).
        case .skycutGuide, .setView, .openFolder, .readDocument, .manageFiles, .openProject, .newProject, .closeProject,
             .saveProject, .getTimeline, .look, .listen, .inspectVideo, .transcribe, .findAudio, .syncVoiceover, .recordScreen,
             .addClips, .editClip, .editClips, .setKeyframes, .setTrack, .splitClip, .freezeFrame, .cutSpeech, .cutToBeat,
             .deleteItems, .duplicateItems, .setTransition, .setText, .setMotion, .setTexts, .setShape, .setShapes, .setFilter,
             .setCanvas, .generateSubtitles, .translateSubtitles, .getSubtitles, .editSubtitles, .exportSubtitles,
             .compressVideos, .burnSubtitles, .convertSubtitles, .getJob, .cancelJob, .undo, .seek:
            return Need()
        }
    }

    /// The step (AIToolRouter.handleRequest, before routing): nil when the call goes on, or the tool's own answer when it cannot
    /// run without a key.
    static func prepare(_ tool: MCPToolName, _ args: AIToolArguments, project: VideoEditProject?) async -> AIToolError? {
        let need = need(tool, args, project: project)
        guard !need.isEmpty else { return nil }
        let account = SkyStudioAccount.shared
        let deadline = Date().addingTimeInterval(SkyStudioAPI.requestTimeout)
        await account.prepareForAI(licence: need.licence, exportWatermark: need.exportWatermark, until: deadline)
        if let withoutKey = need.withoutKey, !account.hasKey { return AIToolError(withoutKey) }
        return nil
    }

    /// get_job's Character receipt path (AIExportTools.job, which takes no line): the job's account is known only from its receipt,
    /// so the wait for the account (the launch's look, /me) comes after the receipt is read and before restore compares them.
    static func prepareAccount() async {
        let deadline = Date().addingTimeInterval(SkyStudioAPI.requestTimeout)
        await SkyStudioAccount.shared.prepareForAI(licence: true, exportWatermark: false, until: deadline)
    }
}
