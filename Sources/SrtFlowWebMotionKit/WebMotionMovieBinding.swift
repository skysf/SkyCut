import CryptoKit
import Foundation

// MARK: - What binds a receipt to its movie
//
// Owns (docs/plans/2026-12-18-code-shots.md, section 7.6): the SHA-256 of a whole movie file (one sequential read: the
// helper hashes the movie it read back, SkyCut hashes a copied one once), a published file's identity (device, inode, size and
// modification time, as a stat gives them: rename(2) keeps all four on one volume, a copy changes them), and the rule a
// receipt must meet to stand for a movie at all: accepted, with each of the six checks exactly once, passed.
// Does not own: publishing a movie and its receipt, or deciding a cache hit (SkyCut's `WebMotionReceipts`).

public struct WebMotionFileIdentity: Codable, Equatable, Sendable {
    public var device: Int64
    public var inode: UInt64
    public var size: Int64
    /// Nanoseconds since 1970.
    public var modified: Int64

    public init(device: Int64, inode: UInt64, size: Int64, modified: Int64) {
        self.device = device
        self.inode = inode
        self.size = size
        self.modified = modified
    }

    /// The identity of the regular file at `url` (not following a symbolic link); nil when there is none.
    public static func of(_ url: URL) -> WebMotionFileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        return WebMotionFileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino), size: Int64(info.st_size), modified: modified)
    }
}

public enum WebMotionMovieDigest {
    /// The SHA-256 (lowercase hex) of the whole file and how many bytes it has, read once from start to end. `read` hears how
    /// many bytes each chunk had (the helper's progress while it hashes a big movie).
    public static func sha256(of url: URL, read: ((Int64) -> Void)? = nil) throws -> (digest: String, bytes: Int64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var bytes: Int64 = 0
        while let chunk = try handle.read(upToCount: 4 * 1_048_576), !chunk.isEmpty {
            hasher.update(data: chunk)
            bytes += Int64(chunk.count)
            read?(Int64(chunk.count))
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), bytes)
    }
}

extension WebMotionResult {
    /// Accepted, and each of the six checks there exactly once and passed (six entries of one check are not six checks).
    public var passedEveryCheck: Bool {
        accepted && checks.count == WebMotionCheckName.allCases.count
            && Set(checks.map(\.name)) == Set(WebMotionCheckName.allCases) && checks.allSatisfy { $0.passed == true }
    }
}
