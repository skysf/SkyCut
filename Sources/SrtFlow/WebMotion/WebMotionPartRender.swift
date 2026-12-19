import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - Drawing part of a shot: checked before anything renders, the helper's composite, and the clip's new recipe
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 7.1, 7.2, 7.5 and 7.7): whether a range of page seconds can be drawn over the
// clip's movie as it is — the new record keeps the shot's length, hit, size, frame rate, format and method; no clean-up is under way;
// the movie is there with a receipt bound to it (a movie rendered before SkyCut could keep parts of one needs a whole render first); its
// key is what its record renders on this Mac today with the method it was drawn with; the range covers some frames but not all; the
// recipe stays within its caps — and else one reason code with plain words (the next step is always to render the whole shot); the
// record to render (the new page over the kept recipe, with the earlier pages it keeps and the movie it keeps samples of); the helper's
// composite; and the kept movie still being that file right before publication.
// Does not own: drawing, seams and the join (the helper), rendering and publishing (WebMotionCache), the commit (WebMotionActions).

enum WebMotionPartRender {
    /// Why part of a shot can't be drawn: one reason code (the AI's `reason`) and plain words; the next step is the whole shot.
    struct Refusal: Error, CustomStringConvertible {
        let reason: String
        let message: String
        /// The call that works instead (nil: the same call without range, the whole shot).
        var next: String? = nil
        var description: String { message }
    }

    /// What a range render keeps and draws.
    struct Plan: Sendable {
        /// The movie whose samples are kept (the clip's own), and its bound receipt.
        let base: URL
        let receipt: WebMotionResult
        /// The frames drawn now, and the page seconds they cover: from the first frame drawn to the first not drawn (the shot's end after
        /// the last), also when the range's ends lie between frames (reported as applied; Codex CXSHOTS6 R9).
        let frames: Range<Int>
        let applied: ClosedRange<Double>
        let composite: WebMotionComposite

        /// The kept movie is still the file the plan named, right before publication (the helper checks it before and after it copies).
        func verify(_ result: WebMotionResult) throws {
            guard WebMotionFileIdentity.of(base) == receipt.movieFile else {
                throw Refusal(reason: "base_changed", message: "The shot's movie changed while part of it was drawn. Nothing was changed.",
                              next: "Repeat this call.")
            }
        }

        /// Still the clip's movie at the commit: the very file the plan kept samples of, where the clip has its movie now (a Save As
        /// meanwhile copied it: another file, so nothing is committed; Codex CXSHOTS4 C1).
        func stillKept(by clip: EditClip?) -> Bool {
            guard let clip, let file = receipt.movieFile else { return false }
            return WebMotionFileIdentity.of(clip.sourceURL) == file && WebMotionFileIdentity.of(base) == file
        }
    }

    /// Checks drawing `from`–`to` (page seconds) of `record` over `clip` as it is, and returns the record to render with its plan.
    static func plan(_ record: WebMotionClipRecord, over clip: EditClip, from: Double, to: Double,
                     cleaningUp: Bool) async throws -> (record: WebMotionClipRecord, plan: Plan) {
        guard !cleaningUp else {
            throw Refusal(reason: "clean_up_running", message: "This project's motion files are being cleaned up.",
                          next: "Repeat this call when the clean-up is done.")
        }
        guard let old = clip.webMotion, let key = old.provenance?.fingerprint else {
            throw Refusal(reason: "not_rendered", message: "This shot has no movie yet: render the whole shot.")
        }
        guard record.duration == old.duration, record.hitTime == old.hitTime, record.width == old.width, record.height == old.height,
              record.fps == old.fps, record.forcedFormat == old.forcedFormat else {
            throw Refusal(reason: "timing_differs", message: "Drawing part of a shot keeps its length, hit, size, frame rate and format; "
                + "this call changes one of them. Render the whole shot.")
        }
        try sameMethod(record, as: old)
        // Before the movie: whatever would bring it back draws it from this recipe, so with an unreadable one only a whole render works
        // (Codex CXSHOTS7 B7).
        if WebMotionParts.problem(with: old) != nil {
            throw Refusal(reason: "recipe_unreadable", message: "This shot's record of its parts can't be read: render the whole shot.")
        }
        let (receipt, there, cleaned) = await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            (WebMotionReceipts.hit(clip.sourceURL), WebMotionCacheFiles.kind(at: clip.sourceURL) != nil,
             WebMotionProjectFiles.CleanMark.read(beside: clip.sourceURL) != nil)
        }
        guard let receipt, WebMotionReceipts.complete(receipt), let digest = receipt.movieSHA256, let file = receipt.movieFile else {
            throw unusable(old, there: there, cleaned: cleaned)
        }
        try await sameKey(old, key: key, beside: clip.sourceURL)
        let frames = try range(from: from, to: to, of: old)
        let recipe = old.parts.map(WebMotionParts.recipe) ?? MotionRecipe.whole(frameCount: frames.count)
        guard case .success(let overlay) = recipe.overlay(frames.drawn) else {
            throw Refusal(reason: "recipe_unreadable", message: "This shot's record of its parts can't be read: render the whole shot.")
        }
        var next = record
        // The kept frames' method and render facts: a template from another shot never brings its own (Codex CXSHOTS4 C5).
        next.provenance = old.provenance
        next.earlier = overlay.sources.dropFirst().map { source in
            source.flatMap { $0 == 0 ? nil : old.earlier[$0 - 1] }
                ?? WebMotionEarlierPage(page: old.page, parametersJSON: old.parametersJSON, fonts: WebMotionEnvironment.fonts(in: old))
        }
        let pages = [record.page.utf8.count + record.parametersJSON.utf8.count]
            + next.earlier.map { $0.page.utf8.count + $0.parametersJSON.utf8.count }
        if let problem = overlay.recipe.capProblem(pageBytes: pages) { throw Refusal(reason: "past_caps", message: problem) }
        let format = receipt.movie?.format ?? .prores4444
        next.parts = WebMotionParts.stored(overlay.recipe, frameHashes: [], base: digest, format: format,
                                           hasAlpha: old.parts?.hasAlpha ?? (format == .prores4444 && receipt.transparent))
        let base = WebMotionBase(path: clip.sourceURL.path, file: file, sha256: digest, frameHashes: receipt.frameHashes,
                                 blankFrames: receipt.blankFrames, moments: receipt.moments ?? [], seeThroughFrames: receipt.seeThroughFrames)
        let composite = WebMotionComposite(encodes: [WebMotionEncodePlan(source: 0, firstFrame: frames.drawn.lowerBound, frames: [frames.drawn])],
                                           base: base)
        return (next, Plan(base: clip.sourceURL, receipt: receipt, frames: frames.drawn, applied: frames.applied, composite: composite))
    }

    /// Why a shot's movie can't be drawn over, and the call that makes it usable (Codex CXSHOTS6 R4), under a name of its own where a movie
    /// is in the way: cleaned up, Render Again; else the shot drawn once as it is. With only its clip_id that is a whole render, which would
    /// drop the parts of a shot drawn in parts, so that one's call names it as well: a call that changes nothing draws it from its parts.
    private static func unusable(_ old: WebMotionClipRecord, there: Bool, cleaned: Bool) -> Refusal {
        if !there, cleaned {
            return Refusal(reason: "movie_cleaned", message: "This shot's movie was cleaned up.",
                           next: "set_motion restore=true draws every cleaned-up motion of this project again, this shot's parts included. Then repeat this call.")
        }
        let once = old.parts == nil ? "Render the shot once as it is: set_motion with only its clip_id. Then repeat this call."
            : "Draw the shot again from its parts, all of them kept: set_motion with its clip_id and name \"\(old.name)\". Then repeat this call."
        return there ? Refusal(reason: "receipt_unbound", message: "This shot's movie was rendered before SkyCut could keep part of one, or its "
            + "receipt is gone.", next: once)
            : Refusal(reason: "movie_missing", message: "This shot's movie isn't there.", next: once)
    }

    /// The new page draws with the method the kept frames were drawn with: both untagged, or the new page's tag names that method.
    private static func sameMethod(_ record: WebMotionClipRecord, as old: WebMotionClipRecord) throws {
        let used = old.provenance?.method.flatMap { MotionMethod(rawValue: $0.used) }
        switch (MotionMethods.declared(in: record.page), used) {
        case (.none, nil): return
        case (.methods(let named), let used?) where named.contains(used): return
        default:
            throw Refusal(reason: "method_differs", message: "The new page doesn't draw with the method the rest of the shot was drawn with. "
                + "Render the whole shot.")
        }
    }

    /// The clip's key is what its record renders on this Mac today with its recorded method: else the kept frames came from another
    /// system, fonts or method, and the new ones wouldn't meet them.
    private static func sameKey(_ old: WebMotionClipRecord, key: String, beside movie: URL) async throws {
        let method: WebMotionAttempts.Method?
        do {
            method = try await WebMotionAttempts(old, policy: .recordedOnly).next()
        } catch {
            throw Refusal(reason: "method_unavailable", message: "The method this shot was drawn with can't draw on this Mac now. Render the whole shot.")
        }
        let today = try await WebMotionCache.place(old, method: method, in: movie.deletingLastPathComponent())
        guard today.record.provenance?.fingerprint == key, movie.lastPathComponent == "motion-\(key).mov" else {
            throw Refusal(reason: "key_changed", message: "This shot's movie was drawn on another system, with other fonts or another method: "
                + "its kept frames can't be joined to new ones. Render the whole shot.")
        }
    }

    /// The frames `from`–`to` draws, on the render's own grid, and the page seconds they cover.
    private static func range(from: Double, to: Double, of record: WebMotionClipRecord) throws -> (drawn: Range<Int>, count: Int,
                                                                                                applied: ClosedRange<Double>) {
        let grid = WebMotionRequest(html: "<p>", parametersJSON: "{}", duration: record.duration, width: record.width, height: record.height,
                                    fps: record.fps, outputPath: "/dev/null.mov")
        let count = grid.frameCount
        switch MotionRecipe.frames(from: from, to: to, frameCount: count, frameOf: grid.firstFrame(atOrAfter:)) {
        case .success(let frames):
            return (frames, count, grid.time(ofFrame: frames.lowerBound)...grid.time(ofFrame: frames.upperBound))
        case .failure(let refusal):
            let (reason, next): (String, String?) = switch refusal {
            case .outside: ("range_outside", "Give a range inside the shot: 0 to \(record.duration) s.")
            case .empty: ("range_empty", "Give a range that covers at least one frame (1/\(record.fps) s).")
            case .whole: ("range_whole", nil)
            case .broken: ("recipe_unreadable", nil)
            }
            throw Refusal(reason: reason, message: refusal.message, next: next)
        }
    }
}
