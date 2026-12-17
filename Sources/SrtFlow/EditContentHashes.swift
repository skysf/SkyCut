import CryptoKit
import Foundation
import SrtFlowCore

// MARK: - A media file's content identity: SHA-256 of the whole file (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: the identity the edit receipt matches media by and the project's word index is keyed by. Computed once per
// file, off the main thread and off Swift's thread pool (one file at a time on `MediaReadQueue.hashing`: reading a whole
// file blocks), and remembered on this Mac per path, inode, device, size and modification time (AppDataFolder
// .contentHashes); computed again when any of those changes. A Python test computes the same hex digest (hashlib.sha256).
// `known` answers from memory and one `stat`, never reading the file: a save, a word write or a snapshot can ask it freely.
// What it doesn't: which files to hash (the receipt's adapters), the word index (ProjectWordStore).

final class EditContentHashes: @unchecked Sendable {
    static let shared = EditContentHashes()

    /// Where a file is and which file it is: a hash is valid only for exactly this.
    struct FileIdentity: Hashable, Codable, Sendable {
        var path: String
        var inode: UInt64
        var device: Int64
        var size: Int64
        var modified: Double

        /// `stat` the file now; nil when it is not a readable regular file.
        static func of(_ url: URL) -> FileIdentity? {
            var info = stat()
            guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
            let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
            return FileIdentity(path: url.standardizedFileURL.path, inode: UInt64(info.st_ino), device: Int64(info.st_dev),
                                size: Int64(info.st_size), modified: modified)
        }

        var key: String { "\(path)|\(inode)|\(device)|\(size)|\(modified)" }
    }

    /// The most remembered files; past it the memo is cut back to half (a hash is cheap to compute again, a memo is not data).
    static let limit = 4_000

    private let lock = NSLock()
    private var memo: [String: String] = [:]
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

    /// The file's hash, computed now when not remembered (one file at a time; the same file asked twice shares one read).
    func hash(_ url: URL) async -> String? {
        guard let identity = FileIdentity.of(url) else { return nil }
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
        lock.withLock {
            running[identity.key] = nil
            // Remembered only when the file is still the one that was read.
            if let digest, FileIdentity.of(url) == identity { memo[identity.key] = digest }
        }
        if digest != nil { saveSoon() }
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
                if memo.count > Self.limit { memo = Dictionary(uniqueKeysWithValues: memo.prefix(Self.limit / 2).map { ($0.key, $0.value) }) }
                return memo
            }
            guard let folder, let file else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
    }
}
