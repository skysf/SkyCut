import CryptoKit
import Foundation
import SrtFlowWebMotionKit

// Immutable rendered movies and page-check receipts. Project files keep the source; this cache can always be rebuilt.
// Its receipts, folder, movie installs and sidecars are read and written on WebMotionCacheFiles.queue.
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
        var receipt: URL { movie.deletingPathExtension().appendingPathExtension("render.json") }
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
            guard let result = readReceipt(place.receipt, movie: place.movie) else { return nil }
            WebMotionProjectFiles.CleanMark.remove(beside: place.movie)
            return Rendered(record: place.record, file: place.movie, result: result, cacheHit: true)
        }
    }

    static func render(_ original: WebMotionClipRecord, directory: URL, force: Bool = false) async throws -> Rendered {
        let place = try await place(original, in: directory)
        // The same fingerprint draws the same frames, so a movie with a passing receipt is reused. `force` renders anyway, for
        // the checks that compare two real renders; a re-render never removes the movie clips and undo may be using.
        if !force, let cached = await cached(place) { return cached }
        let (record, versions, movie, receipt) = (place.record, place.versions, place.movie, place.receipt)
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        }.get()
        var job = WebMotionJob(page: record.page, parameters: Data(record.parametersJSON.utf8), duration: record.duration,
                               width: record.width, height: record.height, fps: record.fps, output: movie)
        job.format = record.forcedFormat == .prores4444 ? .prores4444 : .auto
        let rendered = try await WebMotionRenderer.render(job) { result in
            // Before the movie replaces anything: another system identity, or a receipt that cannot be written, keeps the
            // previous movie (docs/bugfixes/2026-11-19-web-motion-rerender-deletes-cached-movie.md).
            guard result.versions == versions else {
                throw WebMotionRenderError.rendererFailed("The renderer's system identity changed; render again.")
            }
            try JSONEncoder().encode(result).write(to: receipt, options: .atomic)
        }
        // The movie is there, stopped or not: its page goes beside it, its mark goes.
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result {
                WebMotionProjectFiles.CleanMark.remove(beside: movie)
                try writePage(record, movie: movie)
            }
        }.get()
        try Task.checkCancellation()
        return Rendered(record: record, file: movie, result: rendered.result, cacheHit: false)
    }

    private static func readReceipt(_ receipt: URL, movie: URL) -> WebMotionResult? {
        guard FileManager.default.fileExists(atPath: movie.path),
              let data = try? Data(contentsOf: receipt), let result = try? JSONDecoder().decode(WebMotionResult.self, from: data),
              result.accepted, result.checks.count == WebMotionCheckName.allCases.count,
              result.checks.allSatisfy({ $0.passed == true }) else { return nil }
        return result
    }

    static func writePage(_ record: WebMotionClipRecord, movie: URL) throws {
        try record.page.write(to: movie.deletingPathExtension().appendingPathExtension("html"), atomically: true, encoding: .utf8)
        try Data(record.parametersJSON.utf8).write(to: movie.deletingPathExtension().appendingPathExtension("parameters.json"), options: .atomic)
    }
}
