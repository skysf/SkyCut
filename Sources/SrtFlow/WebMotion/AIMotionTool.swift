import Foundation
import SrtFlowMCPKit

// set_motion: render a page or template through the shared UI service and return the clip or its job.
// An AI-written page never asks, in either permission mode (user, 2026-12-05): the locked helper has no network or file
// access (docs/architecture/web-motion-renderer.md). An older client's confirm_token is accepted and ignored (MCPArgumentCheck).
@MainActor
enum AIMotionTool {
    /// Unchanged only when the movie was taken as it was (a cache hit) and neither the clip nor its lane differs: a shot drawn again,
    /// even to the same file, never is (Codex CXSHOTS4 C6).
    static func unchanged(_ placed: WebMotionActions.Placement, expected: EditClip?, lane: WebMotionSourceLane?, now: WebMotionSourceLane?) -> Bool {
        placed.rendered.cacheHit && expected == placed.clip && lane == now
    }

    static var answerWithin: Double = 25

    static func set(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        if try args.bool("restore") == true { return try await AIMotionFiles.restore(args, project) }
        // Ties are a plain edit of the items, never a render (code-shots plan 6.2).
        if args.has("ties") {
            do { return try AIMotionTies.apply(args, project) } catch let refusal as AIMotionTies.Refusal {
                return AIMotionReport.refused(reason: refusal.reason, message: refusal.message,
                                              next: "Read get_timeline: the item and the shot's moments, then try again.")
            }
        }
        let request = try AIMotionRequest(args, state: project.state, playhead: project.clock.time)
        let call = Call(request: request, project: project)
        call.start()
        if let job = call.job { await AIJobs.shared.wait(for: job, seconds: answerWithin) }
        if let result = call.result { return result }
        guard let job = call.job else { throw AIToolError("The motion job could not start.") }
        var payload = AIJobs.shared.json(job).objectValue ?? [:]
        payload["next_step"] = "Wait with get_job and wait_seconds 30. Its result includes the clip, render_seconds, checks and look_times. Do not submit this page again."
        return .ok(.object(payload))
    }

    @MainActor
    private final class Call {
        let request: AIMotionRequest
        let project: VideoEditProject
        let generation: Int
        var task: Task<Void, Never>?
        var job: AIJobs.Job?
        var result: AIToolResult?

        init(request: AIMotionRequest, project: VideoEditProject) {
            self.request = request
            self.project = project
            generation = project.documentGeneration
        }

        func start() {
            job = AIJobs.shared.start(.motion, progress: { nil }, cancel: { [weak self] in self?.task?.cancel() })
            task = Task { await self.run() }
            project.trackImportTask(task!)
        }

        private func run() async {
            guard let job else { return }
            do {
                guard project.isCurrentGeneration(generation), !Task.isCancelled else { throw CancellationError() }
                guard request.replacing == nil || (WebMotionProjectFiles.sameEdit(project.state.clip(with: request.replacing!), request.expectedClip)
                    && WebMotionSourceLane.capture(request.replacing, in: project.state) == request.expectedSourceLane) else {
                    throw AIToolError("The clip or its source track changed before rendering started; no edit was applied. Read get_timeline and retry.")
                }
                let placed = try await WebMotionActions.place(record: request.record, replacing: request.replacing,
                                                              at: request.at, hitAt: request.hitAt, preferring: request.resolvedTarget(in: project.state),
                                                              range: request.range, strict: true, whole: request.whole, project: project)
                var answer = AIMotionReport.success(placed, asked: request.askedFormat, state: project.state, range: request.range)
                // A job may finish after the router has answered. Note and save the edit here exactly once in both cases.
                if !AIMotionTool.unchanged(placed, expected: request.expectedClip, lane: request.expectedSourceLane,
                                           now: WebMotionSourceLane.capture(placed.clip.id, in: project.state)) {
                    AISession.shared.round(for: project).noteChange()
                    answer = await AIProjectTools.saveIfNeverSaved(project, after: answer)
                    answer = AIRoundVersions.reporting(project, in: answer)
                } else if case .object(var payload) = answer.payload {
                    payload["unchanged"] = true
                    answer.payload = .object(payload)
                }
                AIEditorPresenter.reveal(.init(clips: [placed.clip.id], time: placed.clip.timelineStart), project: project)
                answer.changedProject = false
                result = answer
                AIJobs.shared.finish(job, .done, detail: ["result": answer.payload])
            } catch {
                let answer = AIMotionReport.failure(error)
                result = answer
                let cancelled = Task.isCancelled || error is CancellationError
                AIJobs.shared.finish(job, cancelled ? .cancelled : .failed,
                                     message: answer.payload["error"]?.stringValue, detail: ["result": answer.payload])
            }
            task = nil
        }
    }
}
