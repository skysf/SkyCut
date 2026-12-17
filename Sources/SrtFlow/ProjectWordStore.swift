import Foundation
import SrtFlowShared

// MARK: - A project folder's word index: read, merge and write its files one at a time (plan section 5.1)
//
// What it covers: the folder `<project folder>/SkyCut/Words` (several projects in one folder share it: that is the point,
// the media are the same). One serial queue per folder does every read, merge and atomic replace, off the main thread, so
// two writes never race and a read sees whole files. A write names its folder when it starts (the project's folder then):
// a late write lands there, never in a project that took the window since. A write merges and never overwrites (a file of
// another schema is left alone). The revision counts this run's writes to the folder, so a receipt can say which one it read.
// What it doesn't: the file format and its merge rule (ProjectWordFile), who writes (ProjectWordIndexing, the receipt's
// transcription job), hashing (EditContentHashes).

final class ProjectWordStore: @unchecked Sendable {
    /// `SkyCut/Words` beside the project file (the motion movies' `SkyCut/Motion` has the same parent).
    static func folder(forProject url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("SkyCut/Words", isDirectory: true)
    }

    private static let registry = NSLock()
    nonisolated(unsafe) private static var stores: [String: ProjectWordStore] = [:]

    /// The store of the folder this project file is in.
    static func forProject(_ url: URL) -> ProjectWordStore { forFolder(folder(forProject: url)) }

    static func forFolder(_ folder: URL) -> ProjectWordStore {
        let key = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return registry.withLock {
            if let store = stores[key] { return store }
            let store = ProjectWordStore(folder: URL(fileURLWithPath: key, isDirectory: true))
            stores[key] = store
            return store
        }
    }

    let folder: URL
    private let queue: DispatchQueue
    /// Writes to this folder in this run (read and written on `queue` only).
    private var revision = 0

    private init(folder: URL) {
        self.folder = folder
        queue = DispatchQueue(label: "SrtFlow.ProjectWords", qos: .utility)
    }

    func url(for hash: String) -> URL { folder.appendingPathComponent("\(hash).json") }

    // MARK: Writing

    /// Merges `entry` into the file of `hash`. Waits for the folder's queue.
    func merge(_ entry: ProjectWordFile.Entry, hash: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.write(ProjectWordFile(hash: hash, entries: [entry]))
                continuation.resume()
            }
        }
    }

    /// Merges a whole file (a Save As carrying it in). Blocks the caller: only off the main thread (the project file writer).
    func mergeBlocking(_ file: ProjectWordFile) {
        queue.sync { write(file) }
    }

    /// On `queue`: read what is there, merge, replace atomically. A file this SkyCut can't read is never overwritten.
    private func write(_ incoming: ProjectWordFile) {
        let url = url(for: incoming.hash)
        var file = ProjectWordFile(hash: incoming.hash)
        if let data = try? Data(contentsOf: url) {
            guard let existing = try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: data),
                  existing.schema == ProjectWordFile.currentSchema, existing.hash == incoming.hash else { return }
            file = existing
        }
        file.merge(incoming)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ProjectWordFile.encoder().encode(file).write(to: url, options: .atomic)
            revision += 1
        } catch {
            return
        }
    }

    // MARK: Reading

    /// The files of these hashes as they are now (missing or unreadable ones left out), and the revision they are from.
    func read(_ hashes: Set<String>) async -> (revision: Int, files: [String: ProjectWordFile]) {
        await withCheckedContinuation { continuation in
            queue.async {
                var files: [String: ProjectWordFile] = [:]
                for hash in hashes {
                    guard let data = try? Data(contentsOf: self.url(for: hash)),
                          let file = try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: data),
                          file.schema == ProjectWordFile.currentSchema, file.hash == hash else { continue }
                    files[hash] = file
                }
                continuation.resume(returning: (self.revision, files))
            }
        }
    }

    /// One frozen revision of the index for the receipt: every asset key of the form `sha256:<hash>` that has a file.
    func revision(for assets: Set<String>) async -> WordRevision {
        let hashes = Set(assets.compactMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil })
        let read = await read(hashes)
        var words: [String: AssetWords] = [:]
        for (hash, file) in read.files { words["sha256:" + hash] = file.assetWords }
        let label = "\(folder.lastPathComponent) r\(read.revision) (\(read.files.count) of \(hashes.count) files)"
        return WordRevision(revision: label, assets: words)
    }
}
