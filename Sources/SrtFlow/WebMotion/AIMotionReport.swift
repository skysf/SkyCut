import Foundation
import SrtFlowMCPKit
import SrtFlowWebMotionKit

// Structured results preserve the helper's errors verbatim and tell the AI which rendered moments need visual review.
enum AIMotionReport {
    static func checks(_ result: WebMotionResult) -> JSONValue {
        .array(result.checks.map { check in
            ["name": .string(check.name.rawValue), "passed": check.passed.map(JSONValue.bool) ?? .null, "detail": .string(check.detail)]
        })
    }

    /// What the movie became and, when that isn't what was asked or could have been, why.
    static func movie(_ result: WebMotionResult, bytes: Int64, asked: WebMotionFormatRequest?) -> [String: JSONValue] {
        let movie = result.movie ?? WebMotionMovieReport(format: .prores4444)
        var values: [String: JSONValue] = ["format": .string(movie.format.rawValue),
                                          "movie_mb": .number((Double(bytes) / 1_000_000 * 10).rounded() / 10)]
        if let problem = movie.hevcProblem {
            values["format_note"] = .string("The page is opaque, but this Mac could not write HEVC (\(problem)), so the movie is ProRes 4444: "
                + "the same picture, several times the size. Nothing to change in the page.")
        } else if asked == .hevc, movie.format == .prores4444 {
            let since = movie.clearAt.map { " (first at " + String(format: "%.2f", $0) + " s of the page)" } ?? ""
            values["format_note"] = .string("The page has see-through parts\(since), which HEVC can't keep, so the movie is ProRes 4444. For HEVC "
                + "the page must fill every frame with an opaque background.")
        }
        return values
    }

    static func success(_ placement: WebMotionActions.Placement, asked: WebMotionFormatRequest?, state: TimelineState) -> AIToolResult {
        let clip = placement.clip
        let rendered = placement.rendered
        let hit = clip.timelineStart + (rendered.record.hitTime - clip.sourceStart) / max(0.05, clip.speed)
        let times = [clip.timelineStart + clip.timelineDuration * 0.1, hit, clip.timelineStart + clip.timelineDuration * 0.9]
            .filter { $0 >= clip.timelineStart && $0 < clip.timelineEnd }.sorted()
        var payload: [String: JSONValue] = [
            "clip_id": .string(AIShortIDs(state: state).short(clip.id)),
            "template": .string("project:\(clip.id.uuidString.lowercased())"),
            "start": AIFormat.seconds(clip.timelineStart), "end": AIFormat.seconds(clip.timelineEnd),
            "render_seconds": .number(rendered.cacheHit ? 0 : rendered.result.timing.totalSeconds),
            "cache_hit": .bool(rendered.cacheHit), "checks": checks(rendered.result),
            "look_times": .array(times.map(AIFormat.seconds)),
            "next_step": "Use look with these times to review the motion over the picture. Parameters can be changed with set_motion and this clip_id."
        ]
        payload.merge(movie(rendered.result, bytes: clip.info?.fileBytes ?? 0, asked: asked)) { _, new in new }
        if let track = state.location(of: clip.id)?.track { payload["track"] = .string(AITrackName.name(of: track)) }
        if !placement.warnings.isEmpty { payload["warnings"] = .array(placement.warnings.map(JSONValue.string)) }
        return .ok(.object(payload), changed: true)
    }

    static func failure(_ error: Error) -> AIToolResult {
        var payload: [String: JSONValue] = ["error": .string(String(describing: error)), "changed": false,
                                          "guide": "skycut_guide topic=set_motion"]
        if case WebMotionRenderError.rejected(let result) = error {
            payload["error"] = .string(result.failure?.message ?? String(describing: error))
            payload["checks"] = checks(result)
            payload["page_errors"] = .array(result.pageErrors.map(JSONValue.string))
        } else if let error = error as? AIToolError { payload["error"] = .string(error.message) }
        return AIToolResult(payload: .object(payload), isError: true)
    }
}
