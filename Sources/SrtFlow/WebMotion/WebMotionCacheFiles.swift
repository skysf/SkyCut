import Darwin
import Foundation

// MARK: - The web-motion cache folder's files, on a queue of their own
//
// Owns: the queue a motion cache folder's receipts, movie installs and sidecars are read and written on (`SkyCut/Motion`
// beside the project, or a temporary folder for an untitled one), and how a passed render takes its place there: one
// atomic rename(2), never "remove, then move". A published movie only takes a free name (`installNew`): a movie already there,
// used by a clip, its undo history or another project, is never replaced (Codex CXSHOTS6 R1; the checks' forced renders and the
// preview's temporary file use `install`, over what is there).
// Does not own: what is rendered or when (WebMotionCache, WebMotionRenderer), where projects carry movies and which are
// missing (WebMotionProjectFiles, WebMotionRecovery: their `fileExists` checks are not on this queue yet).
//
// Why (2026-11-19, docs/bugfixes/2026-11-19-web-motion-rerender-deletes-cached-movie.md): a same-fingerprint re-render
// removed the cached movie and then moved the new one in; when the move failed (a full, slow or unplugged drive) the movie
// the clip and its undo history used was gone, and a Save As between the two steps carried nothing.
// docs/architecture/web-motion-renderer.md §15.

enum WebMotionCacheFiles {
    /// For the checks only: runs on the queue right before a passed movie is renamed over `destination`. Throwing makes that
    /// install fail as a full or unplugged drive would; a Save As run here lands between the render and the install.
    nonisolated(unsafe) static var beforeInstallForChecks: (@Sendable (URL) throws -> Void)?

    /// One operation at a time: the folder may be on a slow or stuck drive (docs/architecture/blocking-media-reads.md
    /// "Destination drives"), so never the main thread or Swift's cooperative pool.
    static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "SrtFlow.webMotionCache"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Room for a movie of about `bytes` and 1 GB more, so that rendering never fills the drive to the brim. A drive that doesn't say how much
    /// is free counts as having room: the render itself then fails or not.
    static func hasRoom(for bytes: Int64, in folder: URL) async -> Bool {
        await MediaReadQueue.run(on: queue) {
            var place = folder
            while !FileManager.default.fileExists(atPath: place.path), place.pathComponents.count > 1 { place.deleteLastPathComponent() }
            guard let free = freeBytesForChecks ?? free(place) else { return true }
            return free > bytes + 1_000_000_000
        }
    }

    /// What macOS would make room for; drives it doesn't manage say 0 there and answer the plain question.
    private static func free(_ place: URL) -> Int64? {
        let values = try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let usable = values?.volumeAvailableCapacityForImportantUsage, usable > 0 { return usable }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// For the checks only: how much the drive says is free.
    nonisolated(unsafe) static var freeBytesForChecks: Int64?

    /// What lies at `url` (S_IFREG, S_IFDIR, a link…), not following a link; nil for nothing.
    static func kind(at url: URL) -> mode_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }

    /// Moves `staged` (written beside `destination`, so on the same volume) to `destination` only when nothing is there; false, nothing
    /// changed, when something is, also when another SkyCut put it there a moment ago (`RENAME_EXCL`). A drive that can't promise that
    /// (exFAT) is looked at right before. Runs on `queue`.
    static func installNew(_ staged: URL, at destination: URL) throws -> Bool {
        try beforeInstallForChecks?(destination)
        if renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return true }
        let code = errno
        if code == EEXIST { return false }
        if code == ENOTSUP || code == EINVAL {
            guard kind(at: destination) == nil else { return false }
            if rename(staged.path, destination.path) == 0 { return true }
            throw posix(errno)
        }
        throw posix(code)
    }

    private static func posix(_ code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
    }

    /// Moves `staged` (written beside `destination`, so on the same volume) over `destination` in one rename(2).
    /// Runs on `queue`.
    static func install(_ staged: URL, at destination: URL) throws {
        try beforeInstallForChecks?(destination)
        guard rename(staged.path, destination.path) == 0 else { throw posix(errno) }
    }
}
