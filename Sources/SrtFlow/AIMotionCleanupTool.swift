import Foundation
import SrtFlowMCPKit

// MARK: - manage_files action=clean_motion
//
// Owns: the AI's way to Clean Up Motion Files…: the same survey, the same rules and the same deletion as the dialog (WebMotionCleanup), with the
// dialog's facts in the question. In ask mode the person is asked first (AIFileTools.confirmMotionCleanup, one of the places that may ask); full
// access does it and reports. A yes holds for this project as it is open now, this folder, this choice and exactly these movies: when
// something changed meanwhile, it is asked again. Only when the person asked for it (the tool's card says so).
// Does not own: what may go (WebMotionFolderUse), rendering again (AIMotionFiles.restore).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17; docs/architecture/ai-control-mcp.md, items 6, 15 and 64.

@MainActor
enum AIMotionCleanupTool {
    static func clean(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let others = args.others(than: ["action", "project", "include_other_projects", "confirm_token"])
        guard others.isEmpty else { throw AIToolError("clean_motion takes only project, include_other_projects and confirm_token. Leave out: \(others.joined(separator: ", ")).") }
        guard project.documentURL != nil else { throw AIToolError("The project was never saved, so it has no motion folder to clean up.") }
        let includesOthers = try args.bool("include_other_projects") ?? false
        let survey: WebMotionCleanup.Survey
        do { survey = try await WebMotionCleanup.survey(project) } catch { throw AIToolError("Nothing was deleted: \(error.localizedDescription)") }
        let goes = survey.goes(includingOthers: includesOthers)
        if includesOthers { try refuseOthersAtWork(survey) }
        guard !goes.isEmpty else {
            let kept = survey.goes(includingOthers: true).count
            return .ok(["action": "clean_motion", "deleted_movies": 0, "note": .string(kept == 0
                ? "There is no rendered motion movie to delete in this project's folder."
                : "Every movie there is used by \(names(survey)) in the same folder. include_other_projects=true cleans those up too; ask the user first.")])
        }
        let key = "clean_motion:" + ([AIProjectBinding.token(generation: project.documentGeneration), survey.folder.path, "\(includesOthers)"]
            + (includesOthers ? survey.sharing.map(\.url.lastPathComponent) : [])).joined(separator: "|") + "|"
            + goes.sorted().map { "\($0):\(survey.movies[$0]?.file.inode ?? 0)" }.joined(separator: ",")
        if let ask = try AIFileTools.confirmMotionCleanup(question(survey, includesOthers: includesOthers), key: key, args: args) { return ask }
        let outcome: WebMotionCleanup.Outcome
        do {
            outcome = try await WebMotionCleanup.clean(project, survey, includingOthers: includesOthers)
        } catch { throw AIToolError("Nothing was deleted: \(error.localizedDescription)") }
        var result: [String: JSONValue] = [
            "action": "clean_motion", "deleted_movies": .number(Double(outcome.movies)), "freed": .string(size(outcome.bytes)),
            "render_again_takes": .string(AIMotionFiles.about(survey.secondsToRender(includingOthers: includesOthers))),
            "note": .string("Deleted for good, not in the Trash; undo does not bring them back. The project, its motions and exported videos are untouched. "
                + "Tell the user how much was freed, and that the motions have no picture until they are rendered again: Render Again above the "
                + "preview, or set_motion restore=true when they ask.")
        ]
        if !includesOthers, !survey.sharing.isEmpty { result["kept_for"] = .array(survey.sharing.map { .string($0.name) }) }
        if outcome.failed > 0 { result["could_not_delete"] = .number(Double(outcome.failed)) }
        return AIToolResult(payload: .object(result), isError: outcome.movies == 0 && outcome.failed > 0)
    }

    /// Another session's film beside this one is not this session's to take the pictures from.
    private static func refuseOthersAtWork(_ survey: WebMotionCleanup.Survey) throws {
        let sessions = AIProjectSessions.shared, mine = AICallContext.current?.session ?? AIProjectSessions.anonymous
        for other in survey.sharing {
            guard let open = other.open.flatMap(OpenProjects.shared.project(shortID:)), let owner = sessions.owner(of: open), owner.session != mine, sessions.ownership.isActive(owner.session, at: Date()) else { continue }
            throw AIToolError("Nothing was deleted: another AI session (\(owner.client)) is working on “\(other.name)” in the same folder. Leave include_other_projects out, or try again when it is done.")
        }
    }

    private static func names(_ survey: WebMotionCleanup.Survey) -> String {
        survey.sharing.prefix(3).map { "“\($0.name)”" }.joined(separator: ", ") + (survey.sharing.count > 3 ? " and \(survey.sharing.count - 3) more" : "")
    }

    /// The same facts as the dialog.
    private static func question(_ survey: WebMotionCleanup.Survey, includesOthers: Bool) -> String {
        let goes = survey.goes(includingOthers: includesOthers)
        let both = includesOthers && !survey.sharing.isEmpty
        var text = "SkyCut will delete \(goes.count) rendered motion movie(s) of “\(survey.project.deletingPathExtension().lastPathComponent)”"
            + (both ? " and of \(names(survey)) in the same folder" : "") + " for good, not to the Trash. That frees "
            + size(survey.freed(includingOthers: includesOthers))
            + ". The projects, the motions in them and exported videos stay; the motions have no picture until they are rendered again ("
            + AIMotionFiles.about(survey.secondsToRender(includingOthers: includesOthers)) + " in all)."
        if survey.changed { text += " This Mac's macOS or fonts have changed since the motions were made: rendered again, the lettering may look slightly different." }
        if !both, !survey.sharing.isEmpty { text += " Movies that \(names(survey)) in the same folder also uses are kept." }
        return text + " Go ahead?"
    }

    private static func size(_ bytes: Int64) -> String {
        if bytes == 0 { return "0 MB" }
        return bytes < 1_000_000_000 ? "\(max(1, Int((Double(bytes) / 1_000_000).rounded()))) MB" : String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }
}
