import Darwin
import Foundation
import SrtFlowWebMotionKit

// MARK: - Which movies of a Motion folder may be deleted, and who uses them
//
// Owns: the answer for one folder (`SkyCut/Motion` beside some project files), read from the drive: SkyCut's own movies, which of them the
// project files beside it use, and which of them any project shows as an ordinary file, without its page. Those must never go: on 2026-12-13
// three films used a fourth one's credits movie like that, and no page could have brought it back to them.
//   - Only SkyCut's own: a regular file with one link, named motion-<64 hex>.mov, directly in a real folder, whose page is in a project beside it
//     or lies beside it, or whose receipt does. Anything else is never offered.
//   - Beside: any mention of the 64 digits in a project file counts as use (a newer format, a hidden clip, a field nobody thought of), except in
//     its hands-off ranges (`ProjectMotionUse`): they name what the person edited by hand and use no movie.
//   - Shown as an ordinary file: the mark such a project left beside the movie (`WebMotionProjectFiles.plainMark`, since 2026-12-13), and for
//     projects not opened since then, every project file of this Mac that can be found.
//   - Not everything beside it could be read: the answer is unusable (`unreadable`), nothing may be deleted.
//   - `quietly` (nobody asked for this): a project file macOS might ask the person about, or on another drive, is not touched; then the answer
//     is incomplete (`unasked`) and nothing may go silently.
// Does not own: deleting (WebMotionCleanup, WebMotionUnusedRenders), finding project files elsewhere (ProjectFileFinder), open projects' clips in
// memory (their callers add them). Runs on the caller's thread: always `queue`, never the cache folder's (renders and exports wait for that one).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17.

enum WebMotionFolderUse {
    static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "SrtFlow.webMotionFolderUse"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    struct Movie: Equatable, Sendable {
        var url: URL
        var bytes: Int64
        /// What its mark will say: how long rendering it again takes, and about how big it gets.
        var mark: WebMotionProjectFiles.CleanMark
        /// Which file it was when it was looked at; another one that took its name since is not deleted.
        var file: FileID
    }

    struct FileID: Equatable, Sendable {
        var device: Int32
        var inode: UInt64

        /// nil unless there is a regular file with this one name at the place.
        init?(_ url: URL, _ info: inout stat) {
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { return nil }
            (device, inode) = (info.st_dev, info.st_ino)
        }

        static func of(_ url: URL) -> FileID? {
            var info = stat()
            return FileID(url, &info)
        }
    }

    struct Report: Sendable {
        /// SkyCut's own movies, by fingerprint.
        var movies: [String: Movie] = [:]
        /// The project files beside the folder and what each uses.
        var beside: [URL: ProjectMotionUse] = [:]
        /// Used somewhere as a file without its page: stays, whatever anybody chose.
        var ordinary: Set<String> = []
        var unreadable: [URL] = []
        /// Only when `quietly`: project files elsewhere that were left alone.
        var unasked = 0
    }

    /// - Parameters:
    ///   - folder: the Motion folder.
    ///   - elsewhere: the other project files of this Mac (`ProjectFileFinder`); ones beside the folder are left out of it here.
    static func report(folder: URL, elsewhere: [ProjectFileFinder.Found], quietly: Bool = false) -> Report {
        var report = Report()
        let files = movieFiles(in: folder)
        if quietly, files.isEmpty { return report }
        let home = folder.deletingLastPathComponent().deletingLastPathComponent()
        guard let beside = projectFiles(in: home) else {
            report.unreadable = [home]
            return report
        }
        let besidePaths = Set(beside.map(realPath))
        for project in beside {
            switch content(of: project) {
            case .gone: continue
            case .some(let data):
                guard let use = ProjectMotionUse(data) else { fallthrough }
                report.beside[project] = use
                report.ordinary.formUnion(use.ordinary)
            case .notReadable: report.unreadable.append(project)
            }
        }
        for project in files.isEmpty ? [] : elsewhere {
            if quietly, project.mightAsk {
                report.unasked += 1
                continue
            }
            // One that can't be read counts as showing none: since 2026-12-13 such a project has left its own mark.
            guard !besidePaths.contains(realPath(project.url)), case .some(let data) = content(of: project.url) else { continue }
            report.ordinary.formUnion(ProjectMotionUse.ordinary(of: files.keys, in: data))
        }
        let paged = report.beside.values.reduce(into: Set<String>()) { $0.formUnion($1.motions) }
        for (fingerprint, file) in files {
            if FileManager.default.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: file.url).path) { report.ordinary.insert(fingerprint) }
            let receipt = receipt(beside: file.url)
            guard receipt != nil || paged.contains(fingerprint) || WebMotionCache.hasPage(beside: file.url) else { continue }
            report.movies[fingerprint] = Movie(url: file.url, bytes: file.bytes, mark: mark(bytes: file.bytes, receipt: receipt), file: file.id)
        }
        return report
    }

    /// The project files directly in a folder; nil when it can't be listed.
    private static func projectFiles(in folder: URL) -> [URL]? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.filter { VideoEditProjectFile.isProjectFile($0) }
    }

    private enum Content {
        case some(Data)
        /// Deleted since it was listed, or no file at all.
        case gone
        /// No permission, a drive that fails, or a file only iCloud has now (reading it would download it).
        case notReadable
    }

    private static func content(of project: URL) -> Content {
        var info = stat()
        guard stat(project.path, &info) == 0 else { return errno == ENOENT ? .gone : .notReadable }
        guard info.st_mode & S_IFMT == S_IFREG else { return .gone }
        guard info.st_flags & UInt32(SF_DATALESS) == 0, let data = try? Data(contentsOf: project, options: .mappedIfSafe) else { return .notReadable }
        return .some(data)
    }

    /// motion-<64 hex>.mov → its file, when it is a regular one of this folder alone (no link, no second name elsewhere).
    private static func movieFiles(in folder: URL) -> [String: (url: URL, bytes: Int64, id: FileID)] {
        var info = stat()
        for place in [folder.deletingLastPathComponent(), folder] {
            guard lstat(place.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return [:] }
        }
        var found: [String: (url: URL, bytes: Int64, id: FileID)] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".mov") {
            let url = folder.appendingPathComponent(name)
            guard let fingerprint = WebMotionProjectFiles.fingerprint(ofMovie: name), let id = FileID(url, &info) else { continue }
            found[fingerprint] = (url, Int64(info.st_size), id)
        }
        return found
    }

    private static func realPath(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    // MARK: What rendering a movie again takes

    static func receipt(beside movie: URL) -> WebMotionResult? {
        (try? Data(contentsOf: movie.deletingPathExtension().appendingPathExtension("render.json")))
            .flatMap { try? JSONDecoder().decode(WebMotionResult.self, from: $0) }
    }

    /// Movies from before HEVC (no format in the receipt) come back at about three tenths of their size (33 real ones: 8.06 → 2.46 GB).
    private static func mark(bytes: Int64, receipt: WebMotionResult?) -> WebMotionProjectFiles.CleanMark {
        let again = receipt?.movie == nil ? bytes / 10 * 3 : bytes
        return .init(cleanedAt: Date(), bytes: again, seconds: receipt?.timing.totalSeconds ?? Double(bytes) / 60_000_000)
    }

    /// For a motion without a movie or a receipt to go by.
    static var unknown: WebMotionProjectFiles.CleanMark { .init(cleanedAt: Date(), bytes: 50_000_000, seconds: 5) }
}

/// How one project file uses motion movies. Its hands-off ranges (format 42, `ProjectHandsOff.fileKey`) are read as if they weren't there:
/// they name the media the person changed by hand (motion movies too) so that no automatic fix touches it, and use none of it (a range whose
/// movie is gone still holds every fix back). Read as uses, they kept the movies of a motion moved or retyped by hand from every clean-up, in
/// every folder (docs/bugfixes/2026-12-18-hands-off-ranges-kept-motion-movies.md).
struct ProjectMotionUse: Sendable {
    static let namePrefix = Data("motion-".utf8)
    /// Every run of exactly 64 hex digits in the file, its hands-off ranges left out.
    let mentioned: Set<String>
    /// The fingerprints of its motions, the ones it has a page for.
    private(set) var motions: Set<String> = []
    /// Movies named where no page goes with them: an ordinary clip, the media table.
    private(set) var ordinary: Set<String> = []

    /// nil when the file isn't a project's JSON (it can't be judged).
    init?(_ data: Data) {
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], root["timeline"] != nil else { return nil }
        if root.removeValue(forKey: ProjectHandsOff.fileKey) == nil {
            mentioned = ProjectMotionUse.digests(in: data)
        } else {
            // In the rest of the file, written again; should that fail, in all of it, which keeps more.
            var rest: Data?
            if JSONSerialization.isValidJSONObject(root) { rest = try? JSONSerialization.data(withJSONObject: root) }
            mentioned = ProjectMotionUse.digests(in: rest ?? data)
        }
        walk(root, hasPage: false)
    }

    /// Which of these movies a project file elsewhere shows as ordinary files. Hundreds of files are asked (450 of 150 MB on 2026-12-13), and
    /// most name none of them: only one that does is read closely. One that can't be read as JSON counts as showing all it names.
    static func ordinary(of movies: some Collection<String>, in data: Data) -> Set<String> {
        let named = names(in: data).intersection(movies)
        guard !named.isEmpty else { return [] }
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return named }
        root[ProjectHandsOff.fileKey] = nil
        var use = ProjectMotionUse()
        use.walk(root, hasPage: false)
        return use.ordinary.intersection(named)
    }

    private init() { mentioned = [] }

    private mutating func walk(_ node: Any, hasPage: Bool) {
        switch node {
        case let object as [String: Any]:
            let motion = object["webMotion"] as? [String: Any]
            if let fingerprint = (motion?["provenance"] as? [String: Any])?["fingerprint"] as? String { motions.insert(fingerprint) }
            for value in object.values { walk(value, hasPage: hasPage || motion != nil) }
        case let array as [Any]:
            for value in array { walk(value, hasPage: hasPage) }
        case let text as String where !hasPage && text.contains("motion-"):
            ordinary.formUnion(ProjectMotionUse.names(in: Data(text.utf8)))
        default: break
        }
    }

    /// The fingerprints of every motion-<64 hex>.mov in the bytes.
    static func names(in data: Data) -> Set<String> {
        var found: Set<String> = [], from = data.startIndex
        while let prefix = data.range(of: namePrefix, in: from..<data.endIndex) {
            from = prefix.upperBound
            let name = String(decoding: data[prefix.lowerBound...].prefix(75), as: UTF8.self)
            if let fingerprint = WebMotionProjectFiles.fingerprint(ofMovie: name) { found.insert(fingerprint) }
        }
        return found
    }

    private static func digests(in data: Data) -> Set<String> {
        data.withUnsafeBytes { bytes in
            var found: Set<String> = [], start = 0
            for index in 0...bytes.count {
                if index < bytes.count, (48...57).contains(bytes[index]) || (97...102).contains(bytes[index]) { continue }
                if index - start == 64 { found.insert(String(decoding: bytes[start..<index], as: UTF8.self)) }
                start = index + 1
            }
            return found
        }
    }
}
