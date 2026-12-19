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

    static func success(_ placement: WebMotionActions.Placement, asked: WebMotionFormatRequest?, state: TimelineState,
                        range requested: ClosedRange<Double>? = nil) -> AIToolResult {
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
        shots(placement, into: &payload)
        range(requested: requested, placement: placement, into: &payload)
        return .ok(.object(payload), changed: true)
    }

    /// What a code shot's render adds (code-shots plan 5.4, 7.4, 8.3): its moments and their warnings, the moments it shows among
    /// look_times, what a part render drew and kept, a recipe dropped by a whole render, a method other than the page wanted.
    private static func shots(_ placement: WebMotionActions.Placement, into payload: inout [String: JSONValue]) {
        let (clip, rendered) = (placement.clip, placement.rendered)
        if let moments = rendered.record.provenance?.moments, !moments.isEmpty {
            payload["moments"] = .array(moments.map { ["name": .string($0.name), "frame": .number(Double($0.frame)), "time": AIFormat.seconds($0.time)] })
            let piece = TimelineLinkage.Piece(clip)
            let shown = moments.map { piece.time(atSource: $0.time) }.filter { $0 >= clip.timelineStart && $0 < clip.timelineEnd }.prefix(3)
            let looks = (payload["look_times"]?.arrayValue?.compactMap(\.doubleValue) ?? []) + shown
            payload["look_times"] = .array(Array(Set(looks)).sorted().map(AIFormat.seconds))
        }
        if let warnings = rendered.result.momentWarnings, !warnings.isEmpty { payload["moment_warnings"] = .array(warnings.map(JSONValue.string)) }
        if let part = rendered.result.part, !rendered.cacheHit {
            payload["part"] = ["drawn": .array(part.drawn.map { .array([.number(Double($0.lowerBound)), .number(Double($0.upperBound))]) }),
                               "kept_byte_for_byte": part.keptByteForByte.map(JSONValue.bool) ?? .null,
                               "seams_checked_at": .number(Double(part.seamFramesDecoded))]
        }
        if placement.droppedParts {
            // Taken from the cache, nothing was drawn now (Codex CXSHOTS6 R9).
            payload["note"] = rendered.cacheHit ? "The shot shows its newest page's movie, rendered before and reused: its earlier parts are gone."
                : "This render drew every frame with the newest page: the shot's earlier parts are gone."
        }
        if let method = rendered.record.provenance?.method, method.used != method.wanted {
            payload["method"] = ["used": .string(method.used), "wanted": .string(method.wanted), "why": method.why.map(JSONValue.string) ?? .null]
        }
    }

    /// What part of a range render drew: the page seconds asked for and the ones drawn (an end past the shot's is drawn to its end).
    static func range(requested: ClosedRange<Double>?, placement: WebMotionActions.Placement, into payload: inout [String: JSONValue]) {
        guard let requested, let applied = placement.part?.applied else { return }
        payload["range"] = ["requested": [AIFormat.seconds(requested.lowerBound), AIFormat.seconds(requested.upperBound)],
                            "applied": [AIFormat.seconds(applied.lowerBound), AIFormat.seconds(applied.upperBound)]]
    }

    /// A refusal with one reason code and what to do instead; nothing changed.
    static func refused(reason: String, message: String, next: String) -> AIToolResult {
        AIToolResult(payload: .object(["error": .string(message), "reason": .string(reason), "changed": false, "next_step": .string(next),
                                       "guide": "skycut_guide topic=set_motion"]), isError: true)
    }

    /// `range`: the call drew part of a shot (else its next step can't be "without range").
    static func failure(_ error: Error, range: Bool) -> AIToolResult {
        // Part of a shot that can't be drawn this way: one reason, and the whole shot is the next step (code-shots plan 7.2); a movie from
        // before code shots is drawn once as it is, and then the part can be (Codex CXSHOTS4 C6).
        let whole = "Render the whole shot: the same set_motion call without range."
        if let refusal = error as? WebMotionPartRender.Refusal {
            return refused(reason: refusal.reason, message: refusal.message, next: refusal.next ?? whole)
        }
        if case WebMotionRenderError.partRefused(let refusal) = error {
            return refused(reason: refusal.reason.rawValue, message: refusal.message, next: refusal.reason == .baseChanged ? "Repeat this call." : whole)
        }
        // A capability failure reaches the AI only where no other method may be tried: a range, and a shot drawn again from its parts, keep
        // the shot's recorded method.
        if case WebMotionRenderError.capability(let failure) = error {
            return refused(reason: "method_unavailable", message: "The shot's method can't draw here now: \(failure.why)",
                           next: range ? whole : "Draw the whole shot with another method its page names: set_motion with only its clip_id (its earlier parts go).")
        }
        var payload: [String: JSONValue] = ["error": .string(String(describing: error)), "changed": false,
                                          "guide": "skycut_guide topic=set_motion"]
        if case WebMotionRenderError.rejected(let result) = error {
            payload["error"] = .string(result.failure?.message ?? String(describing: error))
            payload["checks"] = checks(result)
            payload["page_errors"] = .array(result.pageErrors.map(JSONValue.string))
        } else if let error = error as? AIToolError {
            payload.merge(error.details) { kept, _ in kept }
            payload["error"] = .string(error.message)
        }
        return AIToolResult(payload: .object(payload), isError: true)
    }
}

extension AIToolError {
    /// A refusal the AI can act on: one reason code and what to do instead (every refusal of set_motion's range and ties and of
    /// add_clips' follow; Codex CXSHOTS4).
    static func refusal(_ message: String, reason: String, next: String) -> AIToolError {
        AIToolError(message, details: ["reason": .string(reason), "next_step": .string(next)])
    }
}
