import Foundation
import SrtFlowMCPKit

// MARK: - What the AI is told about motions without a picture, and set_motion restore=true
//
// Owns: the words of get_timeline, look, export_video and inspect_video when motion movies were cleaned up or are being restored
// (WebMotionReadiness answers, from the drive), and the job that renders cleaned ones again.
// Does not own: rendering (WebMotionRecovery: the same run as the person's Render Again), cleaning up (manage_files clean_motion, AIFileTools).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17; docs/architecture/ai-control-mcp.md, item 64.

@MainActor
enum AIMotionFiles {
    private static let restoreHint = "set_motion restore=true renders them again (a job, no undo step)"

    /// export_video and inspect_video of the timeline: they need every visible motion's picture.
    static func requirePictures(_ state: TimelineState, projectURL: URL?, for what: String) async throws {
        switch await WebMotionReadiness.of(state, projectURL: projectURL) {
        case .ready: return
        case .restoring:
            throw AIToolError("\(what): SkyCut is still rendering motion movies that were missing. Try again in a minute; nothing needs to be restored by hand.")
        case .cleaned(_, let movies, let seconds):
            throw AIToolError("\(what): the project's motion files were cleaned up, so \(movies) motion(s) have no picture. "
                + "Call \(restoreHint), \(about(seconds)), wait for it with get_job, then try again.")
        }
    }

    /// Added to a get_timeline or look answer: which clips have no picture, why, and what helps. Nothing when all are there.
    static func reporting(_ state: TimelineState, projectURL: URL?, at times: [Double]? = nil, in payload: inout [String: JSONValue]) async {
        let readiness = times == nil ? await WebMotionReadiness.of(state.allClips, projectURL: projectURL)
            : await WebMotionReadiness.of(state, projectURL: projectURL, at: times)
        let ids = AIShortIDs(state: state)
        switch readiness {
        case .ready: return
        case .restoring(let clips):
            payload["motions_without_picture"] = ["clips": .array(clips.map { .string(ids.short($0)) }), "why": "being_rendered",
                                                 "note": "SkyCut is rendering these again by itself; look again in a minute."]
        case .cleaned(let clips, _, let seconds):
            payload["motions_without_picture"] = [
                "clips": .array(clips.map { .string(ids.short($0)) }), "why": "cleaned_up",
                "note": .string("Their movies were deleted on purpose to free disk space; everything else about the clips is there. "
                    + "\(restoreHint), \(about(seconds)): do it when the user wants to see, check or export the film.")
            ]
        }
    }

    static func about(_ seconds: Double) -> String { seconds < 45 ? "less than a minute" : "about \(WebMotionEstimate.minutes(seconds)) min" }

    // MARK: set_motion restore=true

    static func restore(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let others = args.others(than: ["restore", "project", "confirm_token"])
        guard others.isEmpty else {
            throw AIToolError.refusal("restore=true goes alone: it renders every cleaned-up motion of the project again. Leave out: \(others.joined(separator: ", ")).",
                                      reason: "restore_with_other", next: "Send set_motion restore=true in a call of its own.")
        }
        let url = project.documentURL
        guard case .cleaned(_, let movies, let seconds) = await WebMotionReadiness.of(project.state.allClips, projectURL: url) else {
            return .ok(["restored": 0, "note": "No motion of this project was cleaned up; nothing to render."])
        }
        let generation = project.documentGeneration
        let status = WebMotionFilesStatus.of(project)
        let job = AIJobs.shared.start(.motion, progress: { status.run.map { Double($0.done) / Double(max(1, $0.total)) } ?? 0 }, cancel: {
            guard project.isCurrentGeneration(generation) else { return }
            Task { await WebMotionRecovery.stop(project) }
        })
        Task { @MainActor in
            let finished = await WebMotionRecovery.renderAgain(project)
            let left: Int
            if case .cleaned(_, let count, _) = await WebMotionReadiness.of(project.state.allClips, projectURL: url) { left = count } else { left = 0 }
            let detail: JSONValue = ["restored": .number(Double(max(0, movies - left))), "still_without_picture": .number(Double(left))]
            if !finished {
                AIJobs.shared.finish(job, .cancelled, message: "The project was closed or replaced meanwhile.", detail: detail)
            } else if let failure = status.failure, left > 0 {
                AIJobs.shared.finish(job, .failed, message: "\(failure.movies) motion(s) could not be rendered: \(failure.reason)", detail: detail)
            } else {
                AIJobs.shared.finish(job, left == 0 ? .done : .cancelled, detail: detail)
            }
        }
        await AIJobs.shared.wait(for: job, seconds: AIMotionTool.answerWithin)
        var payload = AIJobs.shared.json(job).objectValue ?? [:]
        if job.status == .running {
            payload["next_step"] = .string("Wait with get_job and wait_seconds 30 (\(movies) movies, \(about(seconds)) in all). cancel_job stops it and keeps what is done.")
        }
        return AIToolResult(payload: .object(payload), isError: job.status == .failed)
    }
}
