import Foundation

// MARK: - One writer at a time at a motion movie's place, inside one SkyCut
//
// Owns (docs/plans/2026-12-18-code-shots.md, section 7.6; Codex CXSHOTS3 B3): the lock every writer of a movie's place takes —
// publishing a render with its receipt (`WebMotionReceipts.publish`, on the cache queue), binding a copied receipt again
// (`WebMotionReceipts.hit`), and carrying a pair into another project's folder (`WebMotionProjectFiles.carry` /
// `carryReceipt`, from a Save As on the project's writer queue or from a commit that finds its project saved elsewhere). Under
// it "a valid pair is there, keep it" and "nothing valid there, rename mine in" can't be split by another writer. One lock per
// place (the movie's path), recursive (publication asks `hit` inside it), so a Save As waits only for the movies it carries.
// Does not own: what is written; two SkyCuts running at once (Release and Beta each have their own lock: not covered).

enum WebMotionPairLock {
    private static let table = NSLock()
    nonisolated(unsafe) private static var locks: [String: NSRecursiveLock] = [:]

    /// Runs `body` holding the lock of the place `movie` (its receipt and marks go with it).
    static func with<T>(_ movie: URL, _ body: () throws -> T) rethrows -> T {
        let key = movie.standardizedFileURL.path
        table.lock()
        let lock = locks[key] ?? NSRecursiveLock()
        locks[key] = lock
        table.unlock()
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
