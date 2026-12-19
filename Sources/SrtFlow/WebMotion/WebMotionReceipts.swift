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
// - Publication never replaces a movie (Codex CXSHOTS6 R1; only the checks' forced renders do): one there may be shown by another clip,
//   an undo step or another project. A valid pair there is taken when the caller may take it (`accepts`: the same proofs as a fresh
//   render, for an explicit whole render a bound receipt; CXSHOTS4 C4, C6); anything else makes the name taken, and the caller tries
//   the next of the movie's names (`WebMotionCache.places`). The new receipt is staged beside the place first; a receipt left there
//   without its movie (a file only; a folder there makes the name taken) is set aside; the movie is renamed in only where nothing is
//   (RENAME_EXCL) and must then be the very file staged; last the staged receipt is renamed in and the one aside deleted. When the
//   movie can't go in, the one aside comes back, or stays under its own name and the error says so (R2). A crash anywhere in between
//   leaves no receipt at the place, so nothing is a hit and the next request renders again — never an older receipt beside the new
//   movie (CXSHOTS3 B1: a receipt from before code shots, left by a clean-up, made one).
// - Every writer of a place holds its `WebMotionPairLock` (B3): "nothing is there" and "rename mine in" are one step.
// - A render carried into its project's new folder (a Save As while it rendered) takes the first of its names there that holds a pair it
//   may take, with that movie's own facts, or is published there as a pair under the first free one (`carry`; B2).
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

    /// Publishes a passed render (`staged`, beside the place: the same volume) and its receipt at `movie`. nil, nothing changed: something
    /// lies there that can't stand for this render (`accepts`: whether a valid pair found there may), and nothing here ever replaces a
    /// movie a clip, an undo step or another project may use (Codex CXSHOTS6 R1); the caller takes the next name. Only the checks' forced
    /// renders go over what is there. Runs on the queue.
    static func publish(staged: URL, result original: WebMotionResult, at movie: URL, force: Bool,
                        accepts: (WebMotionResult) -> Bool = { _ in true }) throws -> Published? {
        try WebMotionPairLock.with(movie) {
            try beforePublishForChecks?(movie)
            if !force {
                if let existing = hit(movie), accepts(existing) { return Published(result: existing, kept: true) }
                if WebMotionCacheFiles.kind(at: movie) != nil { return nil }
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
            let receipt = url(beside: movie), folder = movie.deletingLastPathComponent()
            // A receipt left there (its movie cleaned up, or replaced by a forced render) goes aside, never anything else under its name:
            // a folder or a link there makes the name taken, and nothing recursive is ever removed here (CXSHOTS6 R2).
            if let kind = WebMotionCacheFiles.kind(at: receipt), kind != S_IFREG { return nil }
            let stagedReceipt = folder.appendingPathComponent(".motion-receipt-\(UUID().uuidString).json")
            let aside = folder.appendingPathComponent(".motion-receipt-before-\(UUID().uuidString).json")
            defer { unlink(stagedReceipt.path) }
            do {
                try write(result, to: stagedReceipt)
                // Aside before the movie goes in: from here to the end a crash leaves no receipt at the place.
                guard rename(receipt.path, aside.path) == 0 || errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } catch {
                throw WebMotionRenderError.rendererFailed("The movie's receipt could not be written: \(error.localizedDescription)")
            }
            let asideKept = WebMotionCacheFiles.kind(at: aside) != nil
            do {
                if force { try WebMotionCacheFiles.install(staged, at: movie) }
                else if try !WebMotionCacheFiles.installNew(staged, at: movie) {
                    // Taken a moment ago by another SkyCut: the receipt that was there comes back (or stays aside, beside theirs), and
                    // the caller takes the next name.
                    _ = restoreNote(aside, to: receipt)
                    return nil
                }
            } catch {
                // The place is as it was: its receipt comes back.
                let note = asideKept ? restoreNote(aside, to: receipt) : ""
                throw WebMotionRenderError.rendererFailed("The movie could not be moved into place: \(error.localizedDescription)" + note)
            }
            do {
                try afterMovieForChecks?(movie)
                // The file at the place must be the one staged (another writer may have replaced it right after the rename): never a
                // receipt binding another file to this render's hash.
                guard WebMotionFileIdentity.of(movie) == file else { throw CocoaError(.fileWriteUnknown) }
                guard rename(stagedReceipt.path, receipt.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } catch {
                // The receipt set aside is of the movie that was there (a forced render replaced it) or of one long gone: it stays, named.
                let note = asideKept ? " The receipt that was there is kept as \(aside.lastPathComponent)." : ""
                throw WebMotionRenderError.rendererFailed("The movie is in place, but its receipt could not be written: \(error.localizedDescription)" + note)
            }
            // The new pair is in: the receipt set aside (a regular file of ours, by name) goes.
            unlink(aside.path)
            return Published(result: result, kept: false)
        }
    }

    /// Puts the receipt set aside back where it was. Throws when it can't: the backup then stays under its own name.
    private static func restore(_ aside: URL, to receipt: URL) throws {
        guard WebMotionCacheFiles.kind(at: aside) != nil else { return }
        guard WebMotionCacheFiles.kind(at: receipt) == nil, rename(aside.path, receipt.path) == 0 else {
            throw WebMotionRenderError.rendererFailed("The receipt that was there is kept as \(aside.lastPathComponent).")
        }
    }

    private static func restoreNote(_ aside: URL, to receipt: URL) -> String {
        do { try restore(aside, to: receipt); return "" } catch { return " \(error)" }
    }

    /// A render carried into its project's motion folder as it is now (a Save As while it rendered moved it), under the first of
    /// `destinations` (its names there, `Rendered.names`) that is free or holds a pair that stands for it (`accepts`): that pair, with its
    /// own result (the movie there may be another render of the fingerprint, HEVC where this one fell back to ProRes), or this render
    /// published there as a pair, bound to the copy's own bytes. `adopted`: the movie there is not this render's file, so the caller reads
    /// its facts from it. A movie there that doesn't stand for it stays, and the next name is tried (Codex CXSHOTS6 R1). Runs on the queue.
    static func carry(_ movie: URL, result: WebMotionResult, to destinations: [URL],
                      accepts: (WebMotionResult) -> Bool) throws -> (result: WebMotionResult, adopted: Bool, index: Int) {
        guard let folder = destinations.first?.deletingLastPathComponent() else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, destination) in destinations.enumerated() {
            if let there = hit(destination), accepts(there) { return (there, true, index) }
        }
        let staged = folder.appendingPathComponent(".motion-carry-\(UUID().uuidString).mov")
        defer { unlink(staged.path) }
        try FileManager.default.copyItem(at: movie, to: staged)
        var unbound = result
        (unbound.movieSHA256, unbound.movieBytes, unbound.movieFile) = (nil, nil, nil)
        for (index, destination) in destinations.enumerated() {
            guard let published = try publish(staged: staged, result: unbound, at: destination, force: false, accepts: accepts) else { continue }
            return (published.result, published.kept, index)
        }
        throw WebMotionRenderError.rendererFailed("Every name for this movie is taken by other files in the project's new motion folder "
            + "(SkyCut/Motion): move the ones no project uses out of it, then render again.")
    }

    private static func write(_ result: WebMotionResult, beside movie: URL) throws {
        try write(result, to: url(beside: movie))
    }

    private static func write(_ result: WebMotionResult, to file: URL) throws {
        try JSONEncoder().encode(result).write(to: file, options: .atomic)
    }
}
