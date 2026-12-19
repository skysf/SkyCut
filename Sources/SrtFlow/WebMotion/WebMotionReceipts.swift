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
//   this one rendered), except for the checks' forced renders. The new receipt is staged beside the place first; the receipt
//   at the place goes; the movie is renamed in and must then be the very file staged; last the staged receipt is renamed in.
//   A crash anywhere in between leaves no receipt at the place, so nothing is a hit and the next request renders again — never
//   an older receipt beside the new movie (Codex CXSHOTS3 B1: a receipt from before code shots, left by a clean-up, made one).
// - Every writer of a place holds its `WebMotionPairLock` (B3): "a valid pair is there" and "rename mine in" are one step.
// - A valid pair is kept only when the caller takes it (`accepts`: the same proofs as a fresh render, and for an explicit whole
//   render a bound receipt; Codex CXSHOTS4 C4, C6); a movie a project shows as an ordinary file (its `.plain` mark) is never
//   replaced (C2); the receipt at the place is set aside, not deleted, until the movie is in, and comes back when it can't be (B1).
// - A render carried into its project's new folder (a Save As while it rendered) takes the pair already there when that is
//   valid, with that movie's own facts, or is published there as a pair (`carry`; B2).
// Does not own: rendering (`WebMotionRenderer`), the fingerprint (`WebMotionCache`), a Save As carrying pairs
// (`WebMotionProjectFiles.carry`), deleting movies (`WebMotionCleanup.deleteMovie`).

enum WebMotionReceipts {
    static func url(beside movie: URL) -> URL { WebMotionClipRecord.receipt(beside: movie) }

    /// A pair a range can be drawn over and an explicit whole render keeps: its receipt binds the movie by its hash and file, and
    /// knows the moments (a receipt from before code shots does neither: one whole render binds it, Codex CXSHOTS4 C6).
    static func complete(_ result: WebMotionResult) -> Bool {
        result.movieSHA256 != nil && result.movieFile != nil && result.moments != nil
    }

    static func read(beside movie: URL) -> WebMotionResult? {
        (try? Data(contentsOf: url(beside: movie))).flatMap { try? JSONDecoder().decode(WebMotionResult.self, from: $0) }
    }

    /// The passed receipt that binds the movie which was `file` when its caller looked (an identity frozen then, never taken now): read
    /// only, nothing hashed or written (the edit receipt asks it: reading changes nothing). nil for another file there since, a copy, a
    /// receipt from before code shots, or none.
    static func bound(_ movie: URL, as file: EditContentHashes.FileIdentity?) -> WebMotionResult? {
        guard let file, let result = read(beside: movie), result.passedEveryCheck, result.movieSHA256 != nil, let bound = result.movieFile,
              file.isFile(bound) else { return nil }
        return result
    }

    /// The receipt that makes `movie` a cache hit, or nil. May hash the movie once (a copy) and write the receipt again.
    static func hit(_ movie: URL) -> WebMotionResult? {
        WebMotionPairLock.with(movie) {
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
    }

    struct Published: Sendable {
        /// The receipt of the movie now at the place.
        var result: WebMotionResult
        /// true: a valid pair was there already and stays; the staged render was not used.
        var kept: Bool
    }

    /// For the checks only: runs on the queue right after the movie's rename, before anything looks at it or its receipt is
    /// renamed in (a crash there, a drive gone, another writer replacing the file).
    nonisolated(unsafe) static var afterMovieForChecks: (@Sendable (URL) throws -> Void)?
    /// For the checks only: runs on the queue right before publication looks at what is at the place already.
    nonisolated(unsafe) static var beforePublishForChecks: (@Sendable (URL) throws -> Void)?

    /// Publishes a passed render (`staged`, beside the place: the same volume) and its receipt at `movie`. Runs on the queue.
    /// `accepts`: whether a valid pair found at the place may stand for this render (else this render replaces it).
    static func publish(staged: URL, result original: WebMotionResult, at movie: URL, force: Bool,
                        accepts: (WebMotionResult) -> Bool = { _ in true }) throws -> Published {
        try WebMotionPairLock.with(movie) {
            try beforePublishForChecks?(movie)
            if !force, let existing = hit(movie), accepts(existing) { return Published(result: existing, kept: true) }
            let manager = FileManager.default
            if manager.fileExists(atPath: movie.path), manager.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: movie).path) {
                throw WebMotionRenderError.rendererFailed("A project shows \(movie.lastPathComponent) as an ordinary file, so SkyCut doesn't "
                    + "replace it. Nothing was changed.")
            }
            var result = original
            if result.movieSHA256 == nil {
                // An older helper, or a copy: hash the staged movie here, before it is published (the receipt must bind it).
                let hashed = try WebMotionMovieDigest.sha256(of: staged)
                (result.movieSHA256, result.movieBytes) = (hashed.digest, hashed.bytes)
            }
            // rename(2) keeps a file's device, inode, size and modification time: the identity the movie will have at the place.
            guard let file = WebMotionFileIdentity.of(staged), result.movieBytes == file.size else {
                throw WebMotionRenderError.rendererFailed("The movie to publish is not the one that was checked.")
            }
            result.movieFile = file
            let stagedReceipt = movie.deletingLastPathComponent().appendingPathComponent(".motion-receipt-\(UUID().uuidString).json")
            let aside = movie.deletingLastPathComponent().appendingPathComponent(".motion-receipt-before-\(UUID().uuidString).json")
            defer { try? manager.removeItem(at: stagedReceipt); try? manager.removeItem(at: aside) }
            do {
                try write(result, to: stagedReceipt)
                // Whatever receipt is at the place goes aside before the movie goes in: from here to the end a crash leaves no receipt.
                guard rename(url(beside: movie).path, aside.path) == 0 || errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } catch {
                throw WebMotionRenderError.rendererFailed("The movie's receipt could not be written: \(error.localizedDescription)")
            }
            do {
                try WebMotionCacheFiles.install(staged, at: movie)
            } catch {
                // The movie at the place is the one before: its receipt comes back (Codex CXSHOTS4, B1's note).
                _ = rename(aside.path, url(beside: movie).path)
                throw WebMotionRenderError.rendererFailed("The movie could not be moved into place: \(error.localizedDescription)")
            }
            do {
                try afterMovieForChecks?(movie)
                // The file at the place must be the one staged (another writer may have replaced it right after the rename): never a
                // receipt binding another file to this render's hash.
                guard WebMotionFileIdentity.of(movie) == file else { throw CocoaError(.fileWriteUnknown) }
                guard rename(stagedReceipt.path, url(beside: movie).path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } catch {
                throw WebMotionRenderError.rendererFailed("The movie is in place, but its receipt could not be written: \(error.localizedDescription)")
            }
            return Published(result: result, kept: false)
        }
    }

    /// A render carried into its project's motion folder as it is now (a Save As while it rendered moved it): the pair there when it is
    /// valid, with its own result (the movie there may be another render of the fingerprint, HEVC where this one fell back to ProRes),
    /// else this render published there as a pair, bound to the copy's own bytes. `adopted`: the movie there is not this render's
    /// file, so the caller reads its facts from it. Runs on the queue (Codex CXSHOTS3 B2).
    static func carry(_ movie: URL, result: WebMotionResult, to destination: URL,
                      accepts: (WebMotionResult) -> Bool) throws -> (result: WebMotionResult, adopted: Bool) {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let there = hit(destination), accepts(there) { return (there, true) }
        let staged = destination.deletingLastPathComponent().appendingPathComponent(".motion-carry-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: staged) }
        try FileManager.default.copyItem(at: movie, to: staged)
        var unbound = result
        (unbound.movieSHA256, unbound.movieBytes, unbound.movieFile) = (nil, nil, nil)
        let published = try publish(staged: staged, result: unbound, at: destination, force: false, accepts: accepts)
        return (published.result, published.kept)
    }

    private static func write(_ result: WebMotionResult, beside movie: URL) throws {
        try write(result, to: url(beside: movie))
    }

    private static func write(_ result: WebMotionResult, to file: URL) throws {
        try JSONEncoder().encode(result).write(to: file, options: .atomic)
    }
}
