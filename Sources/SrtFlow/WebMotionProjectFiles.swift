import Foundation

// Project-relative files for generated motion, separate from imported media and bookmark resolution.
// A carried render is reused on another Mac; only a missing cache is queued here. Rendering belongs to the service.
// A movie cleaned up on purpose leaves a mark in its place (`CleanMark`): missing, but nobody renders it again until asked.
enum WebMotionProjectFiles {
    /// «Cleaned up on purpose» (docs/architecture/web-motion-renderer.md, section 17): a small file where the movie was,
    /// `motion-<sha256>.cleaned`, so it counts for every project beside the folder and travels with it. A movie in that folder always wins
    /// over its mark; one that lies elsewhere (the folder a copy was made from) doesn't.
    struct CleanMark: Codable, Equatable, Sendable {
        var cleanedAt: Date
        /// What the movie took, and how long its render did: the estimates for rendering it again.
        var bytes: Int64
        var seconds: Double

        static func url(beside movie: URL) -> URL { WebMotionClipRecord.cleanMark(beside: movie) }

        static func read(beside movie: URL) -> CleanMark? {
            guard var mark = (try? Data(contentsOf: url(beside: movie))).flatMap({ try? VideoEditProjectIO.makeDecoder().decode(CleanMark.self, from: $0) }) else { return nil }
            mark.bytes = min(max(0, mark.bytes), 1_000_000_000_000)
            mark.seconds = mark.seconds.isFinite ? min(max(0, mark.seconds), 1_000_000) : 0
            return mark
        }

        func write(beside movie: URL) throws {
            try VideoEditProjectIO.makeEncoder().encode(self).write(to: CleanMark.url(beside: movie), options: .atomic)
        }

        /// The movie is there again, or it never went (a file only: unlink never takes a folder).
        static func remove(beside movie: URL) { unlink(url(beside: movie).path) }
    }

    /// «A project shows this movie as an ordinary file, without its page»: `motion-<sha256>.plain` beside it, written when such a project is
    /// saved or opened. No page would bring the movie back there, so nobody ever deletes one with this mark, however hard that project is to
    /// find later (another drive, iCloud, a folder Spotlight doesn't know).
    static func plainMark(beside movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("plain") }

    static func markPlainUses(of media: [URL]) {
        let manager = FileManager.default
        for movie in Set(media) where fingerprint(ofMovie: movie.lastPathComponent) != nil && movie.deletingLastPathComponent().path.hasSuffix("/SkyCut/Motion") {
            let mark = plainMark(beside: movie)
            guard manager.fileExists(atPath: movie.path), !manager.fileExists(atPath: mark.path) else { continue }
            try? Data("A SkyCut project shows this movie as a plain file: Clean Up keeps it.\n".utf8).write(to: mark, options: .atomic)
        }
    }

    /// motion-<64 hex>.mov → the 64 digits; nil for any other name.
    static func fingerprint(ofMovie name: String) -> String? {
        guard name.hasPrefix("motion-"), name.lowercased().hasSuffix(".mov") else { return nil }
        let middle = name.dropFirst(7).dropLast(4)
        return isFingerprint(middle) ? String(middle) : nil
    }

    static func isFingerprint(_ text: some StringProtocol) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func directory(for projectURL: URL) -> URL {
        projectURL.deletingLastPathComponent().appendingPathComponent("SkyCut/Motion", isDirectory: true)
    }

    /// The fingerprint is a SHA-256 digest, never an arbitrary path supplied by a stored page.
    static func filename(for record: WebMotionClipRecord) -> String? {
        guard let fingerprint = record.provenance?.fingerprint, isFingerprint(fingerprint) else { return nil }
        return "motion-\(fingerprint).mov"
    }

    static func movieURL(for record: WebMotionClipRecord, projectURL: URL) -> URL? {
        filename(for: record).map { directory(for: projectURL).appendingPathComponent($0) }
    }

    /// Version equality compares source content (page, parameters, timing), not what its disposable movie is at the moment: where it lives,
    /// and which renderer, macOS and format wrote it (a cleaned-up one rendered again can get another name and size). This value is
    /// comparison only: the real project and version files keep their usable URLs, and ordinary imported media stays exact.
    static func normalizingCacheLocations(in original: TimelineState) -> TimelineState {
        var result = original
        for clip in original.allClips where clip.webMotion != nil { result.update(clip.id) { $0 = withoutItsMovie($0) } }
        return result
    }

    private static func withoutItsMovie(_ original: EditClip) -> EditClip {
        guard original.webMotion != nil else { return original }
        var clip = original
        clip.sourceURL = URL(string: "srtflow-motion-cache:///movie.mov")!
        clip.webMotion?.provenance = nil
        clip.info = nil
        return clip
    }

    /// Still the clip somebody started to edit: the same source and settings. Where its movie lies and which render it is may change underneath
    /// (recovery, Render Again, a Save As); that must not refuse the edit.
    static func sameEdit(_ clip: EditClip?, _ before: EditClip?) -> Bool { clip.map(withoutItsMovie) == before.map(withoutItsMovie) }

    /// Save As carries movies into the new project folder before the JSON is committed, each with its receipt (`carry`), and the mark of one
    /// that was cleaned up (or the copy would render it at once). A cache or a mark causes a save failure only when it existed but could not
    /// be carried; a missing movie never prevents saving its recoverable source page.
    static func preparingForSave(_ original: TimelineState, projectURL: URL) throws -> TimelineState {
        let manager = FileManager.default
        var timeline = original
        for clip in original.allClips {
            guard let record = clip.webMotion, let destination = movieURL(for: record, projectURL: projectURL) else { continue }
            // Cleaned up here: the movie the clip came from (a Save As, then an undo) isn't carried in again.
            if !manager.fileExists(atPath: destination.path), !manager.fileExists(atPath: CleanMark.url(beside: destination).path),
               manager.fileExists(atPath: clip.sourceURL.path) {
                try carry(clip.sourceURL, to: destination)
            } else if manager.fileExists(atPath: destination.path), destination.standardizedFileURL != clip.sourceURL.standardizedFileURL {
                // The file there must be this motion's movie before the clip shows it (Codex CXSHOTS4 C2), else the save is refused.
                // Carried by an earlier save (maybe a SkyCut that carried no receipts): its receipt too, when there is none.
                guard standsFor(destination, source: clip.sourceURL) else {
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "SkyCut/Motion/\(destination.lastPathComponent) "
                        + "beside the new project isn't this project's motion movie. Move it away, then save again."])
                }
                try? carryReceipt(from: clip.sourceURL, to: destination)
            } else if !manager.fileExists(atPath: destination.path) {
                let mark = CleanMark.url(beside: clip.sourceURL), carried = CleanMark.url(beside: destination)
                if manager.fileExists(atPath: mark.path), !manager.fileExists(atPath: carried.path) {
                    try manager.createDirectory(at: carried.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.copyItem(at: mark, to: carried)
                }
            }
            timeline.update(clip.id) { $0.sourceURL = destination }
        }
        return timeline
    }

    /// For the checks only: runs right before a carried movie is moved in, under its place's lock (another SkyCut doesn't hold that one).
    nonisolated(unsafe) static var beforeMoveForChecks: ((URL) throws -> Void)?

    /// Copies a movie into another project's motion folder, then its receipt (docs/plans/2026-12-18-code-shots.md, section 7.6): sizes only,
    /// so a save stays inside its deadline; the receipt's first use hashes the copy once (`WebMotionReceipts.hit`). Used by every save.
    /// The copy is made outside the place's lock, the rest under it (`WebMotionPairLock`, Codex CXSHOTS3 B3); a receipt left at the place
    /// (a file only: anything else there fails the save, untouched) goes aside before the movie is moved in, so the movie never lies
    /// beside a receipt of another file (B1), and comes back when the movie can't go in (CXSHOTS6 R2).
    static func carry(_ source: URL, to destination: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".motion-save-\(UUID().uuidString).mov")
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source, to: temporary)
        guard size(of: temporary) == size(of: source) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The copy of \(source.lastPathComponent) is incomplete."])
        }
        try WebMotionPairLock.with(destination) {
            // Another save or render of the same immutable fingerprint may have put its movie there meanwhile: it stays.
            guard !manager.fileExists(atPath: destination.path) else { return try carryReceipt(from: source, to: destination) }
            let receipt = WebMotionClipRecord.receipt(beside: destination)
            let aside = destination.deletingLastPathComponent().appendingPathComponent(".motion-receipt-before-\(UUID().uuidString).json")
            if let kind = kind(at: receipt) {
                guard kind == S_IFREG, rename(receipt.path, aside.path) == 0 else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "\(receipt.lastPathComponent) in the new project's "
                        + "motion folder isn't a receipt SkyCut can move. Move it away, then save again."])
                }
            }
            do {
                try beforeMoveForChecks?(destination)
                try manager.moveItem(at: temporary, to: destination)
            } catch {
                // The place is as it was: its receipt comes back; when it can't (another SkyCut's is there now), it stays under its own name.
                if kind(at: aside) != nil, kind(at: receipt) != nil || rename(aside.path, receipt.path) != 0 {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "\(error.localizedDescription) "
                        + "The receipt that was there is kept as \(aside.lastPathComponent)."])
                }
                throw error
            }
            try carryReceipt(from: source, to: destination, withItsMovie: true)
            unlink(aside.path)   // the movie is in with its own receipt (or none): the receipt of the file that isn't there any more goes
        }
    }

    /// What lies at `url` (S_IFREG, S_IFDIR, a link…), not following a link; nil for nothing.
    private static func kind(at url: URL) -> mode_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }

    /// The receipt beside `source` goes beside `destination` as it is, when that has none: whether it stands for the movie there is decided
    /// at its first use (`WebMotionReceipts.hit`: the identity, else the hash). Beside a movie that is there on its own (`withItsMovie`
    /// false) only a receipt that binds its movie by its hash: one from before code shots binds nothing and would vouch for whatever
    /// lies there (Codex CXSHOTS3 B2).
    static func carryReceipt(from source: URL, to destination: URL, withItsMovie: Bool = false) throws {
        let manager = FileManager.default
        let receipt = WebMotionClipRecord.receipt(beside: source), carried = WebMotionClipRecord.receipt(beside: destination)
        try WebMotionPairLock.with(destination) {
            guard manager.fileExists(atPath: receipt.path), !manager.fileExists(atPath: carried.path),
                  withItsMovie || bindsItsMovie(receipt) else { return }
            let temporary = destination.deletingLastPathComponent().appendingPathComponent(".motion-save-\(UUID().uuidString).json")
            defer { try? manager.removeItem(at: temporary) }
            try manager.copyItem(at: receipt, to: temporary)
            try manager.moveItem(at: temporary, to: carried)
        }
    }

    /// The receipt names the SHA-256 of the movie it stands for (receipts from code shots on), so `hit` can check any file against it.
    private static func bindsItsMovie(_ receipt: URL) -> Bool {
        guard let data = try? Data(contentsOf: receipt), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["movieSHA256"] is String
    }

    /// The movie at `destination` stands for the clip's (sizes only: a save stays inside its deadline): the size of the clip's own movie;
    /// else another render of the key whose receipt there names that file's size, or (from before code shots, naming none) passed the six
    /// checks such a receipt has; without a receipt, only when the clip's own movie is gone (cleaned up: nothing to compare, the movie
    /// there is taken, as before: checks/ProjectFile/MotionMarks.swift).
    private static func standsFor(_ destination: URL, source: URL) -> Bool {
        let there = size(of: destination), own = size(of: source)
        if let own, there == own { return true }
        guard let data = try? Data(contentsOf: WebMotionClipRecord.receipt(beside: destination)) else { return own == nil }
        guard let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if let bytes = receipt["movieBytes"] as? NSNumber { return bytes.int64Value == there }
        return receipt["movieSHA256"] == nil && passedFromBeforeCodeShots(receipt)
    }

    /// A receipt written before code shots (0.18.85 and earlier): accepted, with each of its six checks once, passed.
    private static func passedFromBeforeCodeShots(_ receipt: [String: Any]) -> Bool {
        guard receipt["accepted"] as? Bool == true, let checks = receipt["checks"] as? [[String: Any]] else { return false }
        let names = checks.compactMap { $0["name"] as? String }
        return Set(names) == ["loads", "frame_entry", "same_twice", "no_blank_frames", "no_page_errors", "no_timeout"]
            && names.count == checks.count && checks.allSatisfy { $0["passed"] as? Bool == true }
    }

    private static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// The project-relative carried movie takes precedence over an absolute path from the original Mac. Existing movies
    /// remain valid across OS/font changes; the rendering service reports provenance differences without replacing them.
    /// Returns the clips to render: missing, not cleaned up on purpose.
    /// Asks the drive on the caller's thread: the project load runs off the main thread; recovery asks `cache` on the cache
    /// folder's queue instead (WebMotionRecovery).
    @discardableResult
    static func refreshWebMotionCaches(in timeline: inout TimelineState, projectURL: URL) -> [UUID] {
        var missing: [UUID] = []
        for clip in timeline.allClips {
            guard let found = cache(for: clip, projectURL: projectURL, exists: onDrive) else { continue }
            if found.sourceURL != clip.sourceURL { timeline.update(clip.id) { $0.sourceURL = found.sourceURL } }
            if found.missing, !found.cleaned { missing.append(clip.id) }
        }
        return missing
    }

    /// Where a web-motion clip's movie is: the carried movie beside the project when it is there, else the stored file, unless it was cleaned
    /// up beside the project. A missing movie points where it belongs beside the project (where recovery renders it), a cleaned one where its
    /// mark is (so the mark is found again).
    struct Cache: Equatable, Sendable {
        var sourceURL: URL
        var missing: Bool
        var cleaned = false
    }

    /// Whether a movie is on the drive: asked on the caller's thread, so never call it on the main thread.
    static let onDrive: @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }

    /// The rule of `refreshWebMotionCaches` for one clip; `exists` asks the drive, on whatever thread the caller chose. nil for
    /// a clip without web motion.
    static func cache(for clip: EditClip, projectURL: URL?, exists: (URL) -> Bool) -> Cache? {
        guard let record = clip.webMotion else { return nil }
        let carried = projectURL.flatMap { movieURL(for: record, projectURL: $0) }
        for place in carried == clip.sourceURL ? [clip.sourceURL] : [carried, clip.sourceURL].compactMap({ $0 }) {
            if exists(place) { return Cache(sourceURL: place, missing: false) }
            if exists(CleanMark.url(beside: place)) { return Cache(sourceURL: place, missing: true, cleaned: true) }
        }
        return Cache(sourceURL: carried ?? clip.sourceURL, missing: true)
    }
}
