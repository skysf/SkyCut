import Foundation
import SrtFlowShared

// MARK: - A project folder's word index: read, merge and write its files one at a time (plan section 5.1)
//
// What it covers: the folder `<project folder>/SkyCut/Words` (several projects in one folder share it: that is the point,
// the media are the same). One serial queue per folder does every read, merge and atomic replace, off the main thread, so
// two writes never race and a read sees whole files (a carry reads its source through that folder's queue, after any write
// still pending there). A write names its folder when it starts (the project's folder then): a late write lands there,
// never in a project that took the window since. A write never destroys: only a file confirmed missing starts empty; a
// file that can't be read, of another schema or of another hash is left alone and the write says so. Fresh recognition
// merges by its own rule, a carry only fills gaps, Save As's follow merges by recognition time, a tie keeping what is here
// (ProjectWordFile). The revision counts this run's writes to the folder, so a receipt can say which one it read.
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
    /// Writes promised but not queued yet (a harvested window waiting for its file's hash): a Save As carry waits for them.
    private let pendingLock = NSLock()
    private var pending = 0
    private var idle: [CheckedContinuation<Void, Never>] = []

    private init(folder: URL) {
        self.folder = folder
        queue = DispatchQueue(label: "SrtFlow.ProjectWords", qos: .utility)
    }

    func url(for hash: String) -> URL { folder.appendingPathComponent("\(hash).json") }

    // MARK: Writes on their way

    /// A write is on its way (reserved before anything slow, such as hashing): carries wait for it.
    func beginPending() { pendingLock.withLock { pending += 1 } }

    /// That write was queued (or given up).
    func endPending() {
        let waiting: [CheckedContinuation<Void, Never>] = pendingLock.withLock {
            pending = max(0, pending - 1)
            guard pending == 0 else { return [] }
            defer { idle = [] }
            return idle
        }
        waiting.forEach { $0.resume() }
    }

    var hasPending: Bool { pendingLock.withLock { pending > 0 } }

    /// Returns once no write is on its way, then after every write queued by then.
    func settled() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now: Bool = pendingLock.withLock {
                if pending == 0 { return true }
                idle.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
        await onQueue { () }
    }

    // MARK: Writing

    /// What a write did.
    enum Outcome: Equatable, Sendable {
        case written
        /// Nothing new for the file.
        case unchanged
        /// The file there was left as it is, and why (unreadable, another schema, another hash, a failed write).
        case kept(String)
    }

    /// Fresh recognition of `hash`: merged by the recognizer's rule. Waits for the folder's queue.
    @discardableResult
    func merge(_ entry: ProjectWordFile.Entry, hash: String) async -> Outcome {
        await onQueue { self.write(ProjectWordFile(hash: hash, entries: [entry]), arriving: .recognized) }
    }

    /// A whole file carried in from another folder (Save As): it only fills what the file here doesn't cover.
    @discardableResult
    func fill(_ file: ProjectWordFile) async -> Outcome {
        await onQueue { self.write(file, arriving: .carried) }
    }

    /// The same, blocking the caller: only off the main thread (the project file writer's queue).
    @discardableResult
    func fillBlocking(_ file: ProjectWordFile) -> Outcome {
        queue.sync { write(file, arriving: .carried) }
    }

    /// A whole file from another folder by its ranges' recognition times (Save As's follow): what it recognized later than
    /// this file replaces what is here, and what this file recognized later or at the same time stays (Codex CXRCPT3 J,
    /// CXRCPT4 1).
    @discardableResult
    func merge(_ file: ProjectWordFile) async -> Outcome {
        await onQueue { self.write(file, arriving: .followed) }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: work()) } }
    }

    /// On `queue`: read what is there, merge or fill, replace atomically. Only a file confirmed missing starts empty.
    private func write(_ incoming: ProjectWordFile, arriving: ProjectWordRanges.Arrival) -> Outcome {
        let url = url(for: incoming.hash)
        var file = ProjectWordFile(hash: incoming.hash)
        switch Self.load(url, hash: incoming.hash) {
        case .missing: break
        case .file(let existing): file = existing
        case .unusable(let why): return .kept(why)
        }
        switch arriving {
        case .carried: guard file.fill(from: incoming) else { return .unchanged }
        case .recognized: for entry in incoming.entries { file.merge(entry) }
        case .followed: file.follow(incoming)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ProjectWordFile.encoder().encode(file).write(to: url, options: .atomic)
            revision += 1
            return .written
        } catch {
            return .kept("could not write \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// A words file as it is on the drive.
    enum Loaded {
        /// Confirmed not there (no such file): the only case that may start an empty one.
        case missing
        case file(ProjectWordFile)
        /// There, but this SkyCut can't use it (unreadable, another schema, another hash): never overwritten.
        case unusable(String)
    }

    /// Blocking: on a store's queue, or for a file no store writes.
    static func load(_ url: URL, hash: String) -> Loaded {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .missing
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            return .missing
        } catch {
            return .unusable("\(url.lastPathComponent) can't be read (\(error.localizedDescription)); it was left as it is")
        }
        guard let file = try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: data) else {
            return .unusable("\(url.lastPathComponent) isn't a words file this SkyCut can read; it was left as it is")
        }
        guard file.schema == ProjectWordFile.currentSchema, file.hash == hash else {
            return .unusable("\(url.lastPathComponent) is of another schema or file; it was left as it is")
        }
        return .file(file)
    }

    // MARK: Reading

    /// The files of these hashes as they are now, the revision they are from, and the ones there but unusable (why).
    func read(_ hashes: Set<String>) async -> (revision: Int, files: [String: ProjectWordFile], unusable: [String]) {
        await onQueue {
            var files: [String: ProjectWordFile] = [:]
            var unusable: [String] = []
            for hash in hashes {
                switch Self.load(self.url(for: hash), hash: hash) {
                case .missing: continue
                case .file(let file): files[hash] = file
                case .unusable(let why): unusable.append(why)
                }
            }
            return (self.revision, files, unusable.sorted())
        }
    }

    /// One file read after every write already queued for this folder (a carry's source). Blocking: off the main thread.
    func readBlocking(_ hash: String) -> ProjectWordFile? {
        queue.sync {
            if case .file(let file) = Self.load(url(for: hash), hash: hash) { return file }
            return nil
        }
    }

    /// One frozen revision of the index for the receipt: every asset key of the form `sha256:<hash>` that has a file, and
    /// the files there that couldn't be read (their words count as unknown).
    func revision(for assets: Set<String>) async -> (words: WordRevision, unusable: [String]) {
        let hashes = Set(assets.compactMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil })
        let read = await read(hashes)
        var words: [String: AssetWords] = [:]
        for (hash, file) in read.files { words["sha256:" + hash] = file.assetWords }
        let label = "\(folder.lastPathComponent) r\(read.revision) (\(read.files.count) of \(hashes.count) files)"
        return (WordRevision(revision: label, assets: words), read.unusable)
    }
}
