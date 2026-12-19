import CryptoKit
import Foundation
import SrtFlowCore
import SrtFlowWebMotionKit

// MARK: - A media file's content identity: SHA-256 of the whole file (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: the identity the edit receipt matches media by and the project's word index is keyed by. Computed once per
// file, off the main thread and off Swift's thread pool (one file at a time on `MediaReadQueue.hashing`: reading a whole
// file blocks), and remembered on this Mac per path, inode, device, size and modification time (AppDataFolder
// .contentHashes); computed again when any of those changes. A digest is given only for the file as it was when asked:
// one that changed while it was read (or since the identity the caller froze) gets none, so a hash never belongs to another
// version of the file. A file that moved keeps its inode, size and time: `known(identity:)` finds its hash under its old
// path too. A Python test computes the same hex digest (hashlib.sha256).
// `known` answers from memory and one `stat`, never reading the file: a save, a word write or a snapshot can ask it freely.
// What it doesn't: which files to hash (the receipt's adapters), the word index (ProjectWordStore).

final class EditContentHashes: @unchecked Sendable {
    static let shared = EditContentHashes()

    /// Where a file is and which file it is: a hash is valid only for exactly this. `statusChanged` (ctime: any write,
    /// rename or replacement into place moves it) is evidence about history, not identity: it takes no part in equality.
    struct FileIdentity: Hashable, Codable, Sendable {
        var path: String
        var inode: UInt64
        var device: Int64
        var size: Int64
        var modified: Double
        var statusChanged: Double = 0

        /// `stat` the file now; nil when it is not a readable regular file.
        static func of(_ url: URL) -> FileIdentity? {
            var info = stat()
            guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
            let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
            let changed = Double(info.st_ctimespec.tv_sec) + Double(info.st_ctimespec.tv_nsec) / 1e9
            return FileIdentity(path: url.standardizedFileURL.path, inode: UInt64(info.st_ino), device: Int64(info.st_dev),
                                size: Int64(info.st_size), modified: modified, statusChanged: changed)
        }

        /// Nothing happened to this file at this path after `date` (seconds since 1970): no write, no rename or copy into
        /// place (a replacement keeping an older modification time still moves the status-change time).
        func untouched(since date: Double) -> Bool { modified <= date && statusChanged <= date }

        /// The very file a motion movie's receipt is bound to (WebMotionReceipts): the same object, size and modification time, its
        /// nanoseconds read as this identity reads them.
        func isFile(_ bound: WebMotionFileIdentity) -> Bool {
            inode == bound.inode && device == bound.device && size == bound.size
                && modified == Double(bound.modified / 1_000_000_000) + Double(bound.modified % 1_000_000_000) / 1e9
        }

        static func == (lhs: FileIdentity, rhs: FileIdentity) -> Bool {
            lhs.path == rhs.path && lhs.inode == rhs.inode && lhs.device == rhs.device && lhs.size == rhs.size
                && lhs.modified == rhs.modified
        }

        func hash(into hasher: inout Hasher) { hasher.combine(key) }

        var key: String { "\(path)|\(inode)|\(device)|\(size)|\(modified)" }
        /// The file object whatever its path: a move or rename keeps it (the waveform store stamps its readings the same way).
        var objectKey: String { "\(inode)|\(device)|\(size)|\(modified)" }
    }

    /// The most remembered files; past it the memo is cut back to half (a hash is cheap to compute again, a memo is not data).
    static let limit = 4_000

    private let lock = NSLock()
    private var memo: [String: String] = [:]
    /// The same hashes by `objectKey` (a moved file's old identity finds them).
    private var byObject: [String: String] = [:]
    private var loaded = false
    private var running: [String: Task<String?, Never>] = [:]
    private let folder: URL?

    init(folder: URL? = AppDataFolder.url(.contentHashes)) {
        self.folder = folder
    }

    private var file: URL? { folder?.appendingPathComponent("hashes.json") }

    /// The hash remembered for the file as it is now, without reading it; nil when it changed or was never hashed.
    func known(_ url: URL) -> String? {
        guard let identity = FileIdentity.of(url) else { return nil }
        return lock.withLock {
            loadIfNeeded()
            return memo[identity.key]
        }
    }

    /// The hash of the file that had this identity, from memory: under its path, or (moved since) under its inode, device,
    /// size and time.
    func known(identity: FileIdentity) -> String? {
        lock.withLock {
            loadIfNeeded()
            return memo[identity.key] ?? byObject[identity.objectKey]
        }
    }

    /// The file's hash, computed now when not remembered (one file at a time; the same file asked twice shares one read).
    /// nil when the file isn't the one `expecting` names, or changed while it was read: a digest is only for the file as it
    /// was when asked.
    func hash(_ url: URL, expecting: FileIdentity? = nil) async -> String? {
        guard let identity = FileIdentity.of(url), expecting == nil || expecting == identity else { return nil }
        let task: Task<String?, Never> = lock.withLock {
            loadIfNeeded()
            if let known = memo[identity.key] { return Task { known } }
            if let running = running[identity.key] { return running }
            let task = Task<String?, Never> {
                await MediaReadQueue.run(on: MediaReadQueue.hashing) { Self.digest(of: url, size: identity.size) }
            }
            running[identity.key] = task
            return task
        }
        let digest = await task.value
        // Given (and remembered) only when the file is still the one that was read.
        let unchanged = FileIdentity.of(url) == identity
        lock.withLock {
            running[identity.key] = nil
            if let digest, unchanged {
                memo[identity.key] = digest
                byObject[identity.objectKey] = digest
            }
        }
        guard unchanged, let digest else { return nil }
        saveSoon()
        return digest
    }

    /// SHA-256 of the whole file, hex. Blocking: only on `MediaReadQueue.hashing`.
    static func digest(of url: URL, size: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var read: Int64 = 0
        while true {
            // nil (or empty) at the end of the file; a thrown error is a failed read.
            let chunk: Data?
            do { chunk = try handle.read(upToCount: 4 << 20) } catch { return nil }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            read += Int64(chunk.count)
        }
        guard read == size else { return nil }   // the file changed while it was read
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: The memo on disk

    /// Called with the lock held.
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let file, let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        memo = stored
        for (key, hash) in stored {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false)
            if parts.count >= 5 { byObject[parts.suffix(4).joined(separator: "|")] = hash }
        }
    }

    private var saving = false

    /// Writes the memo off the caller's thread, once for a burst of new hashes.
    private func saveSoon() {
        let start: Bool = lock.withLock {
            guard !saving else { return false }
            saving = true
            return true
        }
        guard start else { return }
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            let snapshot: [String: String] = lock.withLock {
                saving = false
                if memo.count > Self.limit {
                    memo = Dictionary(uniqueKeysWithValues: memo.prefix(Self.limit / 2).map { ($0.key, $0.value) })
                    byObject = [:]
                    for (key, hash) in memo {
                        let parts = key.split(separator: "|", omittingEmptySubsequences: false)
                        if parts.count >= 5 { byObject[parts.suffix(4).joined(separator: "|")] = hash }
                    }
                }
                return memo
            }
            guard let folder, let file else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
    }
}
