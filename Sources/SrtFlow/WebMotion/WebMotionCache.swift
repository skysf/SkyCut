import CryptoKit
import Foundation
import SrtFlowWebMotionKit

// Immutable rendered movies and page-check receipts. Project files keep the source; this cache can always be rebuilt.
// Its receipts, folder, movie installs and sidecars are read and written on WebMotionCacheFiles.queue; a movie and its
// receipt are published and read as a pair (WebMotionReceipts).
// Code shots (docs/plans/2026-12-18-code-shots.md): a page that names its methods renders with one per attempt, stepping down after a
// capability failure (WebMotionAttempts), each attempt under its own key (the method and its adapter are in it); a shot drawn in parts
// is drawn again encode by encode from its recipe (recovery, Render Again), or gets part of it drawn over its kept movie
// (WebMotionPartRender); the clip records the moments and the method its movie has.
enum WebMotionCache {
    struct Rendered: Sendable {
        var record: WebMotionClipRecord
        var file: URL
        var result: WebMotionResult
        var cacheHit: Bool
    }

    private struct Identity: Encodable {
        var page: String
        var parameters: String
        var duration: Double
        var width: Int
        var height: Int
        var fps: Int
        var versions: WebMotionVersions
        var fonts: [String]
        /// Left out of the identity when SkyCut decides, so only a forced format gives a movie of its own.
        var format: String?
        /// The method and the adapter it drew on, for a page that names its methods; left out for every other page, so their keys stay
        /// as they were (code-shots plan 8.3: a stepped-down movie never shares a file with the intended one).
        var method: String?
        var adapter: String?
        /// A shot drawn in parts: its recipe, its earlier pages and the movie it kept samples of; left out for a shot drawn whole.
        var parts: WebMotionParts.Identity?
    }

    static func fingerprint(_ record: WebMotionClipRecord, versions: WebMotionVersions,
                            fonts: [String] = [], method: String? = nil, adapter: String? = nil) throws -> String {
        let record = try WebMotionParameters.normalized(record)
        let identity = Identity(page: record.page, parameters: try WebMotionParameters.canonical(WebMotionParameters.object(record.parametersJSON)),
                                duration: record.duration, width: record.width, height: record.height, fps: record.fps,
                                versions: versions, fonts: fonts, format: record.forcedFormat?.rawValue, method: method, adapter: adapter,
                                parts: WebMotionParts.identity(of: record))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try encoder.encode(identity)).map { String(format: "%02x", $0) }.joined()
    }

    /// Which movie a record's render has on this Mac today, and the record with that written in.
    struct Place: Sendable {
        var record: WebMotionClipRecord
        var versions: WebMotionVersions
        var movie: URL
    }

    /// Every font a record's pages use: its own, its font fields' values, and its earlier pages' (a composite draws with them all).
    static func fonts(of record: WebMotionClipRecord) -> [String] {
        Array(Set(WebMotionEnvironment.fonts(in: record) + record.earlier.flatMap(\.fonts))).sorted()
    }

    static func place(_ original: WebMotionClipRecord, method: WebMotionAttempts.Method?, in directory: URL) async throws -> Place {
        let original = try WebMotionParameters.normalized(original)
        try WebMotionValidation.validate(original)
        let fonts = fonts(of: original)
        let identity = await MediaReadQueue.run(on: MediaReadQueue.analysis) {
            Result {
                let versions = WebMotionEnvironment.versions
                return (versions, try fingerprint(original, versions: versions, fonts: WebMotionEnvironment.fontIdentities(fonts),
                                                  method: method?.method.rawValue, adapter: method?.adapter))
            }
        }
        let (versions, key) = try identity.get()
        var record = original
        let same = original.provenance?.fingerprint == key
        record.provenance = .init(fingerprint: key, renderer: versions.renderer, macOS: versions.macOS,
                                  macOSBuild: versions.macOSBuild, webKit: versions.webKit, fonts: fonts,
                                  renderedAt: same ? original.provenance!.renderedAt : Date(),
                                  moments: same ? original.provenance?.moments : nil, method: method?.recorded)
        return Place(record: record, versions: versions, movie: directory.appendingPathComponent("motion-\(key).mov"))
    }

    /// The movie a record would get today, when it is there already (another project beside this one rendered it, or this one did under an
    /// older name of it); renders nothing. nil: it would have to be rendered.
    static func existing(_ record: WebMotionClipRecord, directory: URL) async -> Rendered? {
        // A page without the tag has no method (nil), which is not a failure: only a throw is.
        guard let attempts = try? await WebMotionAttempts(record, policy: .recorded),
              case .success(let method) = Result(catching: { try attempts.next() }),
              let place = try? await place(record, method: method, in: directory) else { return nil }
        // A shot drawn in parts takes the movie there under its own key only when each part draws as recorded (C4).
        let same = record.parts != nil && record.provenance?.fingerprint == place.record.provenance?.fingerprint
        guard let found = await cached(place),
              Acceptance(parts: same ? record.parts : nil).problem(with: found.result, found: true) == nil else { return nil }
        return found
    }

    private static func cached(_ place: Place) async -> Rendered? {
        await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            guard let result = WebMotionReceipts.hit(place.movie) else { return nil }
            WebMotionProjectFiles.CleanMark.remove(beside: place.movie)
            return Rendered(record: recording(result, in: place.record), file: place.movie, result: result, cacheHit: true)
        }
    }

    /// The record with what its movie has written in: its moments (a receipt from before code shots knows none: unknown), and for a
    /// shot drawn in parts what each part looks like as drawn.
    static func recording(_ result: WebMotionResult, in record: WebMotionClipRecord) -> WebMotionClipRecord {
        var record = record
        record.provenance?.moments = result.moments?.map { WebMotionClipMoment(name: $0.name, frame: $0.frame, time: $0.time) }
        if var parts = record.parts, WebMotionParts.problem(with: record) == nil, result.frameHashes.count == parts.frameCount {
            for index in parts.parts.indices {
                parts.parts[index].drawn = WebMotionParts.digest(result.frameHashes, parts.parts[index].start..<parts.parts[index].end)
            }
            record.parts = parts
        }
        return record
    }

    /// What a result must show to be taken: rendered now, found cached, or found published by a competing render (Codex CXSHOTS4 C4,
    /// C6). The moments of a failed attempt before it (moments may not depend on the method); drawn again on the same system, each part
    /// as recorded (plan 7.7); asked for in this call, no malformed moments read as none; and a pair found there, for an explicit whole
    /// render, a bound receipt (`WebMotionReceipts.complete`: one from before code shots is drawn again once).
    struct Acceptance: Sendable {
        var expected: [WebMotionMoment]?
        var parts: WebMotionClipParts?
        var strict = false
        var whole = false

        func problem(with result: WebMotionResult, found: Bool) -> String? {
            if let differs = WebMotionAttempts.disagreement(expected, result.moments) { return differs }
            if let parts, !WebMotionParts.drawnTheSame(parts, frameHashes: result.frameHashes) {
                return "The shot's parts don't draw as they did when it was put together, so it can't be put together again: render the whole shot."
            }
            if strict, result.readMomentsAsNone { return "The page's moments can't be read." }
            if found, whole, !WebMotionReceipts.complete(result) { return "The movie there was rendered before SkyCut could keep parts of one." }
            return nil
        }
    }

    /// Renders a record (or takes its movie when it is there). `policy`: which methods a page that names them may use (an explicit render
    /// the best; recovery the recorded one or below). `strict`: a render the AI asked for in this call (malformed moments fail it). `whole`:
    /// an explicit whole render (set_motion without range, the inspector's Re-render), which takes a movie there only with a bound receipt.
    /// A record with parts is drawn again from its recipe with its recorded method; `part` draws only some frames over the clip's kept movie
    /// (`WebMotionPartRender.Plan`, whose record this is).
    static func render(_ original: WebMotionClipRecord, directory: URL, force: Bool = false, policy: WebMotionAttempts.Policy = .best,
                       strict: Bool = false, whole: Bool = false, part: WebMotionPartRender.Plan? = nil) async throws -> Rendered {
        if let problem = WebMotionParts.problem(with: original) { throw WebMotionRenderError.rendererFailed(problem) }
        var attempts = try await WebMotionAttempts(original, policy: original.parts == nil && part == nil ? policy : .recordedOnly)
        while true {
            let method = try attempts.next()
            let place = try await place(original, method: method, in: directory)
            // Drawn again on the same system (the same key): every part must draw as it did (plan 7.7). On another one it renders afresh.
            let proveParts = part == nil && original.parts != nil && original.provenance?.fingerprint == place.record.provenance?.fingerprint
            let acceptance = Acceptance(expected: attempts.moments, parts: proveParts ? original.parts : nil, strict: strict, whole: whole)
            // The same fingerprint draws the same frames, so a movie with a passing receipt is reused when it shows what a fresh render
            // must. `force` renders anyway, for the checks that compare two real renders; a re-render never removes the movie clips and
            // undo may be using.
            if !force, let cached = await cached(place) {
                if acceptance.problem(with: cached.result, found: true) == nil { return cached }
                // A project shows that movie as an ordinary file: it is never drawn again in its place, so an explicit whole render takes
                // it unbound when that is all it lacks (CXSHOTS4: publication would refuse it).
                var unbound = acceptance
                unbound.whole = false
                if whole, unbound.problem(with: cached.result, found: true) == nil, await shownAsFile(place.movie) { return cached }
            }
            do {
                return try await renderOnce(place, method: method, acceptance: acceptance, force: force, strict: strict, part: part)
            } catch WebMotionRenderError.capability(let failure) {
                guard let method else { throw WebMotionRenderError.capability(failure) }
                try attempts.failed(method.method, failure)
            }
        }
    }

    private static func renderOnce(_ place: Place, method: WebMotionAttempts.Method?, acceptance: Acceptance, force: Bool,
                                   strict: Bool, part: WebMotionPartRender.Plan?) async throws -> Rendered {
        let (record, versions, movie, directory) = (place.record, place.versions, place.movie, place.movie.deletingLastPathComponent())
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        }.get()
        var job = WebMotionJob(page: record.page, parameters: Data(record.parametersJSON.utf8), duration: record.duration,
                               width: record.width, height: record.height, fps: record.fps, output: movie)
        job.format = record.forcedFormat == .prores4444 ? .prores4444 : .auto
        job.method = method?.method.rawValue
        job.capability = method?.method == .webgpu ? method?.capability : nil
        job.strictMoments = strict
        job.composite = part?.composite ?? WebMotionParts.redraw(record)
        let kept = PublishedBox()
        let rendered = try await WebMotionRenderer.render(job, verify: { result in
            // Before the movie replaces anything: another system identity keeps the previous movie
            // (docs/bugfixes/2026-11-19-web-motion-rerender-deletes-cached-movie.md).
            guard result.versions == versions else {
                throw WebMotionRenderError.rendererFailed("The renderer's system identity changed; render again.")
            }
            // A step-down whose moments differ from the attempt before, parts that don't draw as recorded: refused.
            if let problem = acceptance.problem(with: result, found: false) { throw WebMotionRenderError.rendererFailed(problem) }
            try part?.verify(result)
        }, publish: { staged, result in
            // The movie, then its receipt bound to it; never over a valid pair another render published meanwhile that shows the same.
            let published = try WebMotionReceipts.publish(staged: staged, result: result, at: movie, force: force,
                                                           accepts: { acceptance.problem(with: $0, found: true) == nil })
            kept.value = published.kept
            return published.result
        })
        // The movie is there, stopped or not: its page goes beside it, its mark goes.
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result {
                WebMotionProjectFiles.CleanMark.remove(beside: movie)
                try writePage(record, movie: movie)
            }
        }.get()
        try Task.checkCancellation()
        return Rendered(record: recording(rendered.result, in: record), file: movie, result: rendered.result, cacheHit: kept.value)
    }

    /// A project shows the movie as an ordinary file (its `.plain` mark): it is never replaced.
    static func shownAsFile(_ movie: URL) async -> Bool {
        await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            FileManager.default.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: movie).path)
        }
    }

    /// Whether publication kept a valid pair it found in place (set on the cache queue, read after the render returned).
    private final class PublishedBox: @unchecked Sendable {
        var value = false
    }

    static func writePage(_ record: WebMotionClipRecord, movie: URL) throws {
        try record.page.write(to: movie.deletingPathExtension().appendingPathExtension("html"), atomically: true, encoding: .utf8)
        try Data(record.parametersJSON.utf8).write(to: movie.deletingPathExtension().appendingPathExtension("parameters.json"), options: .atomic)
    }
}
