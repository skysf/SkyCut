import Foundation
import SrtFlowWebMotionKit

// MARK: - A rendered movie and its receipt, published and read as a pair
//
// Owns (docs/plans/2026-12-18-code-shots.md, section 7.6; docs/architecture/web-motion-renderer.md, section 15): where a
// movie's receipt lies, whether the receipt beside a movie makes a cache hit, and publishing a passed render with its
// receipt. Everything here runs on `WebMotionCacheFiles.queue`.
// - A hit needs a receipt that passed every check (six distinct names) and stands for this very file: the identity a stat
//   gives equals the one recorded at publication, or else (a copy: Save As, a copied folder) the file hashes as recorded, and
//   then the receipt is written again with the copy's identity. A receipt from before code shots has no digest and keeps the
//   old rule (the movie is there): nothing renders again because of this, and such a receipt can't be a range's base.
// - Publication never goes over a movie whose receipt makes a hit (another render of the fingerprint published one while
//   this one rendered), except for the checks' forced renders. The movie is renamed into place first; then its receipt,
//   bound to the identity the movie has after the rename, is written atomically. A crash in between leaves the earlier
//   receipt (bound to the earlier file) or none, so nothing is a hit and the next request renders again.
// Does not own: rendering (`WebMotionRenderer`), the fingerprint (`WebMotionCache`), carrying a pair into another project's
// folder (`WebMotionProjectFiles.carry`), deleting movies (`WebMotionCleanup.deleteMovie`).

enum WebMotionReceipts {
    static func url(beside movie: URL) -> URL { WebMotionClipRecord.receipt(beside: movie) }

    static func read(beside movie: URL) -> WebMotionResult? {
        (try? Data(contentsOf: url(beside: movie))).flatMap { try? JSONDecoder().decode(WebMotionResult.self, from: $0) }
    }

    /// The receipt that makes `movie` a cache hit, or nil. May hash the movie once (a copy) and write the receipt again.
    static func hit(_ movie: URL) -> WebMotionResult? {
        guard let file = WebMotionFileIdentity.of(movie), let result = read(beside: movie), result.passedEveryCheck else { return nil }
        guard let digest = result.movieSHA256 else { return result }
        if result.movieFile == file { return result }
        guard result.movieBytes.map({ $0 == file.size }) ?? true,
              let hashed = try? WebMotionMovieDigest.sha256(of: movie), hashed.digest == digest,
              WebMotionFileIdentity.of(movie) == file else { return nil }
        var rebound = result
        rebound.movieFile = file
        rebound.movieBytes = hashed.bytes
        // Best effort: a folder that can't be written to is hashed again next time.
        try? write(rebound, beside: movie)
        return rebound
    }

    struct Published: Sendable {
        /// The receipt of the movie now at the place.
        var result: WebMotionResult
        /// true: a valid pair was there already and stays; the staged render was not used.
        var kept: Bool
    }

    /// For the checks only: runs on the queue between the movie's rename and its receipt's write (a crash there, a drive gone).
    nonisolated(unsafe) static var afterMovieForChecks: (@Sendable (URL) throws -> Void)?
    /// For the checks only: runs on the queue right before publication looks at what is at the place already.
    nonisolated(unsafe) static var beforePublishForChecks: (@Sendable (URL) throws -> Void)?

    /// Publishes a passed render (`staged`, beside the place: the same volume) and its receipt at `movie`. Runs on the queue.
    static func publish(staged: URL, result original: WebMotionResult, at movie: URL, force: Bool) throws -> Published {
        try beforePublishForChecks?(movie)
        if !force, let existing = hit(movie) { return Published(result: existing, kept: true) }
        var result = original
        if result.movieSHA256 == nil {
            // An older helper: hash the staged movie here, before it is published (the receipt must bind it).
            let hashed = try WebMotionMovieDigest.sha256(of: staged)
            (result.movieSHA256, result.movieBytes) = (hashed.digest, hashed.bytes)
        }
        do {
            try WebMotionCacheFiles.install(staged, at: movie)
        } catch {
            throw WebMotionRenderError.rendererFailed("The movie could not be moved into place: \(error.localizedDescription)")
        }
        guard let file = WebMotionFileIdentity.of(movie), result.movieBytes == file.size else {
            throw WebMotionRenderError.rendererFailed("The movie that was moved into place is not the one that was checked.")
        }
        result.movieFile = file
        do {
            try afterMovieForChecks?(movie)
            try write(result, beside: movie)
        } catch {
            throw WebMotionRenderError.rendererFailed("The movie is in place, but its receipt could not be written: \(error.localizedDescription)")
        }
        return Published(result: result, kept: false)
    }

    private static func write(_ result: WebMotionResult, beside movie: URL) throws {
        try JSONEncoder().encode(result).write(to: url(beside: movie), options: .atomic)
    }
}
