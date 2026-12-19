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
        /// The fingerprints its movie may be named by here today, the one it has first (`places`): a render carried into another folder takes
        /// the first of them that is free or stands for it there.
        var names: [String] = []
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
        /// The next name for the same drawing, when a movie that can't stand for it has the one before (`places`); left out for the
        /// first, so every key is as it was.
        var variant: Int?
    }

    static func fingerprint(_ record: WebMotionClipRecord, versions: WebMotionVersions, fonts: [String] = [], method: String? = nil,
                            adapter: String? = nil, variant: Int? = nil) throws -> String {
        let record = try WebMotionParameters.normalized(record)
        let identity = Identity(page: record.page, parameters: try WebMotionParameters.canonical(WebMotionParameters.object(record.parametersJSON)),
                                duration: record.duration, width: record.width, height: record.height, fps: record.fps,
                                versions: versions, fonts: fonts, format: record.forcedFormat?.rawValue, method: method, adapter: adapter,
                                parts: WebMotionParts.identity(of: record), variant: variant)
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

    /// How many names one drawing may take beside the project: its key, then variants of it.
    static let names = 8

    /// Every name a record's render may take here today, in the order tried (Codex CXSHOTS6 R1): the name its clip has already when it is
    /// one of them, then the key, then the key's variants. Nothing ever replaces a movie that is there: one that can't stand for the render
    /// (from before code shots for an explicit whole render, other moments or parts, a file without its receipt) keeps its name for the
    /// clips, undo steps and other projects that use it, and the render takes the next name; the clean-ups delete what nothing uses.
    static func places(_ original: WebMotionClipRecord, method: WebMotionAttempts.Method?, in directory: URL) async throws -> [Place] {
        let original = try WebMotionParameters.normalized(original)
        try WebMotionValidation.validate(original)
        let fonts = fonts(of: original)
        let identity = await MediaReadQueue.run(on: MediaReadQueue.analysis) {
            Result {
                let versions = WebMotionEnvironment.versions, files = WebMotionEnvironment.fontIdentities(fonts)
                return (versions, try (0..<names).map { try fingerprint(original, versions: versions, fonts: files, method: method?.method.rawValue,
                                                                        adapter: method?.adapter, variant: $0 == 0 ? nil : $0) })
            }
        }
        let (versions, keys) = try identity.get()
        let own = keys.firstIndex { $0 == original.provenance?.fingerprint }
        return ((own.map { [$0] } ?? []) + keys.indices.filter { $0 != own }).map { index in
            let key = keys[index], same = index == own
            var record = original
            record.provenance = .init(fingerprint: key, renderer: versions.renderer, macOS: versions.macOS,
                                      macOSBuild: versions.macOSBuild, webKit: versions.webKit, fonts: fonts,
                                      renderedAt: same ? original.provenance!.renderedAt : Date(),
                                      moments: same ? original.provenance?.moments : nil, method: method?.recorded)
            return Place(record: record, versions: versions, movie: directory.appendingPathComponent("motion-\(key).mov"))
        }
    }

    /// The name a record's render has here today: its clip's own when it is one of them, else the key.
    static func place(_ original: WebMotionClipRecord, method: WebMotionAttempts.Method?, in directory: URL) async throws -> Place {
        try await places(original, method: method, in: directory)[0]
    }

    /// The movie a record would get today, when it is there already (another project beside this one rendered it, or this one did under an
    /// older name of it); renders nothing. nil: it would have to be rendered.
    static func existing(_ record: WebMotionClipRecord, directory: URL) async -> Rendered? {
        // A page without the tag has no method (nil), which is not a failure: only a throw is.
        guard let attempts = try? await WebMotionAttempts(record, policy: .recorded),
              case .success(let method) = Result(catching: { try attempts.next() }),
              let places = try? await places(record, method: method, in: directory) else { return nil }
        // A shot drawn in parts takes a movie there under one of its names only when each part draws as recorded (C4).
        let same = record.parts != nil && places.contains { $0.record.provenance?.fingerprint == record.provenance?.fingerprint }
        return await cached(places, acceptance: Acceptance(parts: same ? record.parts : nil, knows: record.provenance?.moments != nil))
    }

    /// The first movie there, under one of the names, that stands for the render (`acceptance`).
    private static func cached(_ places: [Place], acceptance: Acceptance) async -> Rendered? {
        for place in places {
            if var found = await cached(place), acceptance.problem(with: found.result, found: true) == nil {
                found.names = names(places, first: place)
                return found
            }
        }
        return nil
    }

    private static func names(_ places: [Place], first: Place) -> [String] {
        let own = first.record.provenance?.fingerprint
        return (own.map { [$0] } ?? []) + places.compactMap { $0.record.provenance?.fingerprint }.filter { $0 != own }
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
    /// render, a bound receipt (`WebMotionReceipts.complete`: one from before code shots is drawn again once). For a clip that knows its
    /// moments (`knows`), a pair found there must know them too: a movie from before them, still under the first name after the clip's own
    /// was cleaned up, would leave every item tied to them behind.
    struct Acceptance: Sendable {
        var expected: [WebMotionMoment]?
        var parts: WebMotionClipParts?
        var strict = false
        var whole = false
        var knows = false

        func problem(with result: WebMotionResult, found: Bool) -> String? {
            if let differs = WebMotionAttempts.disagreement(expected, result.moments) { return differs }
            if let parts, !WebMotionParts.drawnTheSame(parts, frameHashes: result.frameHashes) {
                return "The shot's parts don't draw as they did when it was put together, so it can't be put together again: render the whole shot."
            }
            if strict, result.readMomentsAsNone { return "The page's moments can't be read." }
            if found, whole, !WebMotionReceipts.complete(result) { return "The movie there was rendered before SkyCut could keep parts of one." }
            if found, knows, result.moments == nil { return "The movie there was rendered before moments." }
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
            let places = try await places(original, method: method, in: directory)
            // Drawn again on the same system (one of its names today): every part must draw as it did (plan 7.7). On another one it
            // renders afresh.
            let proveParts = part == nil && original.parts != nil
                && places.contains { $0.record.provenance?.fingerprint == original.provenance?.fingerprint }
            let acceptance = Acceptance(expected: attempts.moments, parts: proveParts ? original.parts : nil, strict: strict, whole: whole,
                                        knows: original.provenance?.moments != nil)
            // The same fingerprint draws the same frames, so a movie with a passing receipt is reused when it shows what a fresh render
            // must. `force` renders anyway, for the checks that compare two real renders; a re-render never removes the movie clips and
            // undo may be using (`places`).
            if !force, let cached = await cached(places, acceptance: acceptance) { return cached }
            do {
                return try await renderOnce(places, method: method, acceptance: acceptance, force: force, strict: strict, part: part)
            } catch WebMotionRenderError.capability(let failure) {
                guard let method else { throw WebMotionRenderError.capability(failure) }
                try attempts.failed(method.method, failure)
            }
        }
    }

    private static func renderOnce(_ places: [Place], method: WebMotionAttempts.Method?, acceptance: Acceptance, force: Bool,
                                   strict: Bool, part: WebMotionPartRender.Plan?) async throws -> Rendered {
        let (record, versions, directory) = (places[0].record, places[0].versions, places[0].movie.deletingLastPathComponent())
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        }.get()
        // The output names only the folder the render works beside; publication picks the name (`places`).
        var job = WebMotionJob(page: record.page, parameters: Data(record.parametersJSON.utf8), duration: record.duration,
                               width: record.width, height: record.height, fps: record.fps, output: places[0].movie)
        job.format = record.forcedFormat == .prores4444 ? .prores4444 : .auto
        job.method = method?.method.rawValue
        job.capability = method?.method == .webgpu ? method?.capability : nil
        job.strictMoments = strict
        job.composite = part?.composite ?? WebMotionParts.redraw(record)
        let chosen = PublishedBox()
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
            // The movie, then its receipt bound to it, under the first free name: a pair another render published meanwhile that shows
            // the same is taken, anything else there keeps its name (R1).
            for (index, place) in (force ? Array(places.prefix(1)) : places).enumerated() {
                guard let published = try WebMotionReceipts.publish(staged: staged, result: result, at: place.movie, force: force,
                                                                    accepts: { acceptance.problem(with: $0, found: true) == nil }) else {
                    leave(place)
                    continue
                }
                chosen.value = (index, published.kept)
                return published.result
            }
            throw WebMotionRenderError.rendererFailed("Every name for this movie is taken by other files in the project's motion folder: "
                + "clean up the motion files, then render again.")
        })
        let place = places[chosen.value.index], movie = place.movie
        // The movie is there, stopped or not: its page goes beside it, its mark goes.
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result {
                WebMotionProjectFiles.CleanMark.remove(beside: movie)
                try writePage(place.record, movie: movie)
            }
        }.get()
        try Task.checkCancellation()
        return Rendered(record: recording(rendered.result, in: place.record), file: movie, result: rendered.result, cacheHit: chosen.value.kept,
                        names: names(places, first: place))
    }

    /// The name publication took and whether it kept a valid pair it found there (set on the cache queue, read after the render returned).
    private final class PublishedBox: @unchecked Sendable {
        var value = (index: 0, kept: false)
    }

    static func writePage(_ record: WebMotionClipRecord, movie: URL) throws {
        let files = pageFiles(beside: movie)
        try record.page.write(to: files[0], atomically: true, encoding: .utf8)
        try Data(record.parametersJSON.utf8).write(to: files[1], options: .atomic)
    }

    private static func pageFiles(beside movie: URL) -> [URL] {
        ["html", "parameters.json"].map { movie.deletingPathExtension().appendingPathExtension($0) }
    }

    /// The page a movie was drawn from lies beside it: SkyCut's own, also without a receipt (WebMotionFolderUse).
    static func hasPage(beside movie: URL) -> Bool {
        pageFiles(beside: movie).allSatisfy { WebMotionCacheFiles.kind(at: $0) == S_IFREG }
    }

    /// A movie a render left there and took the next name for. One without a receipt (an older Save As carried none; a publication cut short)
    /// gets its page beside it: once its clip shows the new movie no project names it, and the clean-ups must still know it for SkyCut's own.
    private static func leave(_ place: Place) {
        guard WebMotionCacheFiles.kind(at: place.movie) == S_IFREG, WebMotionReceipts.read(beside: place.movie) == nil else { return }
        try? writePage(place.record, movie: place.movie)
    }
}
