import CryptoKit
import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - A code shot drawn in parts: the project's recipe against SrtFlowShared's rules
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 7.5 and 7.7): the stored recipe (`WebMotionClipParts`) as a `MotionRecipe` and
// back; the pages a composite draws with (source 0 = the record's own page, 1… = `earlier`); the SHA-256 of a part's frames as drawn
// ("drawn the same" on recovery); whether a record's recipe can be drawn again; what identifies a recipe in a movie's key; and the
// helper's composite that draws every encode again (recovery, Render Again). No I/O.
// Does not own: the rules (MotionRecipe), rendering and publishing (WebMotionCache, WebMotionPartRender), the AI's request.

enum WebMotionParts {
    static func recipe(_ parts: WebMotionClipParts) -> MotionRecipe {
        MotionRecipe(frameCount: parts.frameCount, encodes: parts.encodes.map { .init(source: $0.source, firstFrame: $0.firstFrame) },
                     parts: parts.parts.map { .init(start: $0.start, end: $0.end, encode: $0.encode) })
    }

    /// The recipe as the project keeps it, with each part's frames digested from `frameHashes` (the composite's receipt).
    static func stored(_ recipe: MotionRecipe, frameHashes: [String], base: String, format: WebMotionMovieFormat,
                       hasAlpha: Bool) -> WebMotionClipParts {
        WebMotionClipParts(
            frameCount: recipe.frameCount, encodes: recipe.encodes.map { .init(source: $0.source, firstFrame: $0.firstFrame) },
            parts: recipe.parts.map { .init(start: $0.start, end: $0.end, encode: $0.encode, drawn: digest(frameHashes, $0.frames)) },
            base: base, format: format.rawValue, hasAlpha: hasAlpha)
    }

    /// SHA-256 (hex) of the frame hashes in `frames`, in order: what a part looked like as drawn.
    static func digest(_ frameHashes: [String], _ frames: Range<Int>) -> String {
        guard frames.lowerBound >= 0, frames.upperBound <= frameHashes.count else { return "" }
        let joined = frameHashes[frames].joined(separator: "\n")
        return SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The pages of a composite, source by source: the record's own, then the earlier ones.
    static func sources(of record: WebMotionClipRecord) -> [WebMotionSource] {
        [WebMotionSource(html: record.page, parametersJSON: record.parametersJSON)]
            + record.earlier.map { WebMotionSource(html: $0.page, parametersJSON: $0.parametersJSON) }
    }

    /// Why the record's recipe can't be drawn again, or nil: a recipe that didn't read, isn't a recipe, has another number of frames
    /// than the record's render, names pages it doesn't keep, or a format this build doesn't know.
    static func problem(with record: WebMotionClipRecord) -> String? {
        guard let parts = record.parts else { return nil }
        let recipe = recipe(parts)
        let frames = WebMotionRequest.frameCount(duration: record.duration, fps: record.fps)
        guard parts != .unreadable, recipe.problems().isEmpty, recipe.frameCount == frames, parts.parts.count == recipe.parts.count,
              record.earlier.count == recipe.sourceCount - 1, WebMotionMovieFormat(rawValue: parts.format) != nil,
              !(parts.format == WebMotionMovieFormat.hevc.rawValue && parts.hasAlpha) else {
            return "Its record of which page drew which frames can't be read, so the shot can't be put together again: render the whole shot."
        }
        return nil
    }

    /// The helper's composite that draws every encode of the record's recipe again from its page, nothing kept (recovery).
    static func redraw(_ record: WebMotionClipRecord) -> WebMotionComposite? {
        guard let parts = record.parts, problem(with: record) == nil else { return nil }
        let plans = recipe(parts).encodePlans().map { WebMotionEncodePlan(source: $0.source, firstFrame: $0.firstFrame, frames: $0.frames) }
        return WebMotionComposite(earlier: Array(sources(of: record).dropFirst()), encodes: plans, base: nil,
                                  format: WebMotionMovieFormat(rawValue: parts.format), hasAlpha: parts.hasAlpha)
    }

    /// Whether every part of `frameHashes` digests as the recipe recorded ("drawn the same").
    static func drawnTheSame(_ parts: WebMotionClipParts, frameHashes: [String]) -> Bool {
        parts.parts.allSatisfy { digest(frameHashes, $0.start..<$0.end) == $0.drawn }
    }

    /// What identifies a recipe in a movie's key: its parts and encodes, each earlier page's digest, the base it kept samples of.
    struct Identity: Encodable {
        var parts: [[Int]]
        var encodes: [[Int]]
        var sources: [String]
        var base: String
        var format: String
        var alpha: Bool
    }

    static func identity(of record: WebMotionClipRecord) -> Identity? {
        guard let parts = record.parts else { return nil }
        let sources = record.earlier.map { page in
            SHA256.hash(data: Data((page.page + "\u{0}" + page.parametersJSON + "\u{0}" + page.fonts.joined(separator: ",")).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        return Identity(parts: parts.parts.map { [$0.start, $0.end, $0.encode] }, encodes: parts.encodes.map { [$0.source, $0.firstFrame] },
                        sources: sources, base: parts.base, format: parts.format, alpha: parts.hasAlpha)
    }
}
