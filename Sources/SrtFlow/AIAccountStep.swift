import Foundation
import SrtFlowMCPKit

// MARK: - The account check: what an AI call needs from the Sky Studio account, answered at once (no AI call waits for it)
//
// What this owns (PR #603 review round 3, the redesign the user approved): which AI calls need the Sky Studio account (the
// licence, the key or /me) by the branch they take (`need`), and the one synchronous check the router makes right after the
// argument check (`check`), from memory only (SkyStudioAccount.aiReadiness): before the call joins a line, claims a project,
// starts a round, moves a window or quotes. While the account is being checked (the key not read yet, an ask, Allow or a key
// change in flight, an answer that ran out being asked again in the background) the call answers `account_checking` with
// `retry_after: 2` and does nothing, so the AI's retry is a new call; a failed check answers its real reason; a paid tool without
// a key answers its own missing-key error. Without a key nothing reaches the network. Editing, reads, skycut_guide, this Mac's
// voices and the user's own styles take no check. Three calls decide later, by their real branch, still without waiting:
// export_video when its project's line reaches it (a video only, AIExportTools.snapshot) and again when its encode starts;
// recipes when it reads one of Sky Studio's styles; get_job when it finds a Character receipt.
// The plan never refuses a call here: every plan runs every tool (checks/sky-studio-wiring/ai-for-everyone.sh pins both).
// Not this file: the account's state (SkyStudioAccount), the rules (SkyCutGates), the tools.

@MainActor
enum AIAccountStep {
    /// What one call needs: nil = nothing. `withoutKey`: the tool's own answer without a key (a paid tool that cannot run).
    struct Need: Equatable {
        var withoutKey: String?
    }

    /// The class, by branch: every tool whose code reads the licence, the key or /me before anything else. Exhaustive on purpose:
    /// a new tool does not compile until it is placed here.
    static func need(_ tool: MCPToolName, _ args: AIToolArguments) -> Need? {
        switch tool {
        // Paid, and nothing to do without a key.
        case .generateMedia, .upscaleClip, .changeVoice:
            return Need(withoutKey: SkyStudioJobKey.Problem.noKey.message)
        // Sky Studio's craft cards and voice library, the user's characters, the cloud name check of a saved style.
        case .craftCards, .listVoices, .manageVoices, .listCharacters, .getCharacter, .manageCharacters, .saveRecipe:
            return Need()
        // Changing the permission mode records or revokes the voice standing consent with Sky Studio (decided before anything is
        // written): checked only when the mode really changes; the current mode sent again, with local settings or not, is not.
        case .setSettings:
            guard let mode = (try? args.string("ai_access_mode")).flatMap(AIAccessMode.init(rawValue:)), mode != AIAccessStore.shared.mode
            else { return nil }
            return Need()
        case .addVoiceover:
            // Installing this Mac's own voices (download_voices) and a Kokoro voice by name ask no one. Any other voice, or a
            // recovery, asks Sky Studio when there is a key (without one, a stand-in on this Mac); a library voice has no stand-in.
            if (try? args.bool("download_voices")) == true { return nil }
            if args.has("resume") { return Need() }
            switch SkyStudioVoicePick.ask(try? args.string("voice")) {
            case nil: return nil
            case .library(let id)?: return Need(withoutKey: AIVoiceoverInput.libraryNeedsKey(id))
            case _?: return Need()
            }
        // Answered from memory with the account's state (get_status, get_settings: `checking`), or decided later by the real
        // branch (export_video at its line and its encode, recipes reading a Sky Studio style, get_job with a Character receipt).
        case .getStatus, .getSettings, .exportVideo, .recipes, .getJob:
            return nil
        // Nothing from the account.
        case .skycutGuide, .setView, .openFolder, .readDocument, .manageFiles, .openProject, .newProject, .closeProject,
             .saveProject, .getTimeline, .look, .listen, .inspectVideo, .transcribe, .findAudio, .syncVoiceover, .recordScreen,
             .addClips, .editClip, .editClips, .setKeyframes, .setTrack, .splitClip, .freezeFrame, .cutSpeech, .cutToBeat,
             .deleteItems, .duplicateItems, .setTransition, .setText, .setMotion, .setTexts, .setShape, .setShapes, .setFilter,
             .setCanvas, .generateSubtitles, .translateSubtitles, .getSubtitles, .editSubtitles, .exportSubtitles,
             .compressVideos, .burnSubtitles, .convertSubtitles, .cancelJob, .undo, .seek:
            return nil
        }
    }

    /// The router's check, right after the argument check: nil when the call goes on; otherwise its answer, at once.
    static func check(_ tool: MCPToolName, _ args: AIToolArguments) -> AIToolError? {
        guard let need = need(tool, args) else { return nil }
        if let unready = unready(nothingDone: "Nothing was done") { return unready }
        if let withoutKey = need.withoutKey, !SkyStudioAccount.shared.hasKey { return AIToolError(withoutKey) }
        return nil
    }

    /// The answer while the account is not ready (nil when it is): `account_checking` with `retry_after`, or the failure's real
    /// reason. `nothingDone`: what the AI is told did not happen ("Nothing was exported").
    static func unready(nothingDone: String) -> AIToolError? {
        unready(SkyStudioAccount.shared.licenceMoment(), nothingDone: nothingDone)
    }

    /// The same from a licence already taken (an export's encode start keeps one for its whole job: AIExportTools).
    static func unready(_ licence: SkyStudioAccount.LicenceMoment, nothingDone: String) -> AIToolError? {
        switch licence.readiness {
        case .ready: return nil
        case .checking: return checking(nothingDone: nothingDone)
        case .failed(let problem):
            return AIToolError(SkyCutGates.accountFailure(license: licence.license, problem: problem) + " " + nothingDone + ".")
        }
    }

    /// `account_checking`: the call did nothing, so the AI calls again after `retry_after` seconds (a new call; no token).
    static func checking(nothingDone: String) -> AIToolError {
        let seconds = SkyCutGates.checkingRetryAfter
        return AIToolError("SkyCut is checking the user's Sky Studio account. \(nothingDone). Call again with the same arguments in "
                            + "\(seconds) seconds.",
                           details: ["code": "account_checking", "retry_after": .number(Double(seconds))])
    }
}
