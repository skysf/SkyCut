import CryptoKit
import Foundation
import SrtFlowWebMotionKit

// Immutable rendered movies and page-check receipts. Project files keep the source; this cache can always be rebuilt.
// Its receipts, folder, movie installs and sidecars are read and written on WebMotionCacheFiles.queue; a movie and its
// receipt are published and read as a pair (WebMotionReceipts).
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
    }

    static func fingerprint(_ record: WebMotionClipRecord, versions: WebMotionVersions,
                            fonts: [String] = []) throws -> String {
        let record = try WebMotionParameters.normalized(record)
        let identity = Identity(page: record.page, parameters: try WebMotionParameters.canonical(WebMotionParameters.object(record.parametersJSON)),
                                duration: record.duration, width: record.width, height: record.height, fps: record.fps,
                                versions: versions, fonts: fonts, format: record.forcedFormat?.rawValue)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try encoder.encode(identity)).map { String(format: "%02x", $0) }.joined()
    }

    /// Which movie a record's render has on this Mac today, and the record with that written in.
    private struct Place: Sendable {
        var record: WebMotionClipRecord
        var versions: WebMotionVersions
        var movie: URL
    }

    private static func place(_ original: WebMotionClipRecord, in directory: URL) async throws -> Place {
        let original = try WebMotionParameters.normalized(original)
        try WebMotionValidation.validate(original)
        let fonts = WebMotionEnvironment.fonts(in: original)
        let identity = await MediaReadQueue.run(on: MediaReadQueue.analysis) {
            Result {
                let versions = WebMotionEnvironment.versions
                return (versions, try fingerprint(original, versions: versions, fonts: WebMotionEnvironment.fontIdentities(fonts)))
            }
        }
        let (versions, key) = try identity.get()
        var record = original
        record.provenance = .init(fingerprint: key, renderer: versions.renderer, macOS: versions.macOS,
                                  macOSBuild: versions.macOSBuild, webKit: versions.webKit, fonts: fonts,
                                  renderedAt: original.provenance?.fingerprint == key ? original.provenance!.renderedAt : Date())
        return Place(record: record, versions: versions, movie: directory.appendingPathComponent("motion-\(key).mov"))
    }

    /// The movie a record would get today, when it is there already (another project beside this one rendered it, or this one did under an
    /// older name of it); renders nothing. nil: it would have to be rendered.
    static func existing(_ record: WebMotionClipRecord, directory: URL) async -> Rendered? {
        guard let place = try? await place(record, in: directory) else { return nil }
        return await cached(place)
    }

    private static func cached(_ place: Place) async -> Rendered? {
        await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            guard let result = WebMotionReceipts.hit(place.movie) else { return nil }
            WebMotionProjectFiles.CleanMark.remove(beside: place.movie)
            return Rendered(record: place.record, file: place.movie, result: result, cacheHit: true)
        }
    }

    static func render(_ original: WebMotionClipRecord, directory: URL, force: Bool = false) async throws -> Rendered {
        let place = try await place(original, in: directory)
        // The same fingerprint draws the same frames, so a movie with a passing receipt is reused. `force` renders anyway, for
        // the checks that compare two real renders; a re-render never removes the movie clips and undo may be using.
        if !force, let cached = await cached(place) { return cached }
        let (record, versions, movie) = (place.record, place.versions, place.movie)
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        }.get()
        var job = WebMotionJob(page: record.page, parameters: Data(record.parametersJSON.utf8), duration: record.duration,
                               width: record.width, height: record.height, fps: record.fps, output: movie)
        job.format = record.forcedFormat == .prores4444 ? .prores4444 : .auto
        let kept = PublishedBox()
        let rendered = try await WebMotionRenderer.render(job, verify: { result in
            // Before the movie replaces anything: another system identity keeps the previous movie
            // (docs/bugfixes/2026-11-19-web-motion-rerender-deletes-cached-movie.md).
            guard result.versions == versions else {
                throw WebMotionRenderError.rendererFailed("The renderer's system identity changed; render again.")
            }
        }, publish: { staged, result in
            // The movie, then its receipt bound to it; never over a valid pair another render published meanwhile.
            let published = try WebMotionReceipts.publish(staged: staged, result: result, at: movie, force: force)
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
        return Rendered(record: record, file: movie, result: rendered.result, cacheHit: kept.value)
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
