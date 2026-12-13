import Darwin
import Foundation
import SrtFlowWebMotionKit

// MARK: - Which movies of a Motion folder may be deleted, and who uses them
//
// Owns: the answer for one folder (`SkyCut/Motion` beside some project files), read from the drive: SkyCut's own movies, which of them the
// project files beside it use, and which of them any project anywhere uses as an ordinary file, without its page. Those must never go:
// on 2026-12-13 three films used a fourth one's credits movie like that, and no page could have brought it back to them.
//   - Only SkyCut's own: a regular file with one link, named motion-<64 hex>.mov, directly in a real folder, whose page is in a project beside it
//     or whose receipt lies beside it. Anything else is never offered.
//   - Beside: any mention of the 64 digits in a project file counts as use (a newer format, a hidden clip, a field nobody thought of).
//   - A project file beside it that can't be read makes the answer unusable (`unreadable`): nothing may be deleted then.
//   - `quietly` (nobody asked for this): a project file macOS might ask the person about is not opened; what it could name stays. It can only
//     name a movie that was there when it was written, so an older one is never opened, whoever asked.
// Does not own: deleting (WebMotionCleanup, WebMotionUnusedRenders), finding project files elsewhere (ProjectFileFinder), open projects' clips in
// memory (their callers add them). Runs on the caller's thread: always `WebMotionCacheFiles.queue`.
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17.

enum WebMotionFolderUse {
    struct Movie: Equatable, Sendable {
        var url: URL
        var bytes: Int64
        /// What its mark will say: how long rendering it again takes, and about how big it gets.
        var mark: WebMotionProjectFiles.CleanMark
    }

    struct Report: Sendable {
        /// SkyCut's own movies, by fingerprint.
        var movies: [String: Movie] = [:]
        /// The project files beside the folder and what each uses.
        var beside: [URL: ProjectMotionUse] = [:]
        /// Used somewhere as a file without its page: stays, whatever anybody chose.
        var ordinary: Set<String> = []
        var unreadable: [URL] = []
    }

    /// - Parameters:
    ///   - folder: the Motion folder.
    ///   - elsewhere: the other project files of this Mac (`ProjectFileFinder`); ones beside the folder are left out of it here.
    static func report(folder: URL, elsewhere: [ProjectFileFinder.Found], quietly: Bool = false) -> Report {
        var report = Report()
        let files = movieFiles(in: folder)
        guard !files.isEmpty else { return report }
        let home = folder.deletingLastPathComponent().deletingLastPathComponent()
        let beside = projectFiles(in: home), besidePaths = Set(beside.map(realPath))
        for project in beside {
            guard let written = written(project) else { continue }
            guard !written.inCloud, let data = try? Data(contentsOf: project, options: .mappedIfSafe), let use = ProjectMotionUse(data) else {
                report.unreadable.append(project)
                continue
            }
            report.beside[project] = use
            report.ordinary.formUnion(use.ordinary)
        }
        for project in elsewhere where !besidePaths.contains(realPath(project.url)) {
            guard let written = written(project.url) else { continue }
            if written.inCloud || project.mightAsk {
                let nameable = files.filter { $0.value.since <= written.at }.keys
                if written.inCloud || quietly { report.ordinary.formUnion(nameable) }
                if written.inCloud || quietly || nameable.isEmpty { continue }
            }
            // One that can't be read here (a saved version on its way out, a file without permission) is no project of this folder.
            guard let data = try? Data(contentsOf: project.url, options: .mappedIfSafe) else { continue }
            report.ordinary.formUnion(ProjectMotionUse.ordinary(of: files.keys, in: data))
        }
        let paged = report.beside.values.reduce(into: Set<String>()) { $0.formUnion($1.mentioned) }
        for (fingerprint, file) in files {
            let receipt = receipt(beside: file.url)
            guard receipt != nil || paged.contains(fingerprint) else { continue }
            report.movies[fingerprint] = Movie(url: file.url, bytes: file.bytes, mark: mark(bytes: file.bytes, receipt: receipt))
        }
        return report
    }

    /// The project files directly in a folder.
    static func projectFiles(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { VideoEditProjectFile.isProjectFile($0) }
    }

    /// When a project file was last written, and whether only iCloud has its content now (reading it would download it). nil: no file.
    private static func written(_ project: URL) -> (at: TimeInterval, inCloud: Bool)? {
        var info = stat()
        guard stat(project.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return (seconds(info.st_mtimespec), info.st_flags & UInt32(SF_DATALESS) != 0)
    }

    private static func seconds(_ time: timespec) -> TimeInterval { TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000 }

    /// motion-<64 hex>.mov → its file and since when it is there, when it is a regular one of this folder alone (no link, no second name
    /// elsewhere).
    private static func movieFiles(in folder: URL) -> [String: (url: URL, bytes: Int64, since: TimeInterval)] {
        var info = stat()
        for place in [folder.deletingLastPathComponent(), folder] {
            guard lstat(place.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return [:] }
        }
        var found: [String: (url: URL, bytes: Int64, since: TimeInterval)] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            guard let fingerprint = fingerprint(ofMovie: name) else { continue }
            let url = folder.appendingPathComponent(name)
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { continue }
            found[fingerprint] = (url, Int64(info.st_size), min(seconds(info.st_birthtimespec), seconds(info.st_mtimespec)))
        }
        return found
    }

    static func fingerprint(ofMovie name: String) -> String? {
        guard name.hasPrefix("motion-"), name.hasSuffix(".mov") else { return nil }
        let middle = name.dropFirst(7).dropLast(4)
        guard middle.utf8.count == 64, middle.utf8.allSatisfy(ProjectMotionUse.isHexDigit) else { return nil }
        return String(middle)
    }

    private static func realPath(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    // MARK: What rendering a movie again takes

    static func receipt(beside movie: URL) -> WebMotionResult? {
        (try? Data(contentsOf: movie.deletingPathExtension().appendingPathExtension("render.json")))
            .flatMap { try? JSONDecoder().decode(WebMotionResult.self, from: $0) }
    }

    /// Movies from before HEVC (no format in the receipt) come back at about three tenths of their size (33 real ones: 8.06 → 2.46 GB).
    private static func mark(bytes: Int64, receipt: WebMotionResult?) -> WebMotionProjectFiles.CleanMark {
        let again = receipt?.movie == nil ? bytes * 3 / 10 : bytes
        return .init(cleanedAt: Date(), bytes: again, seconds: receipt?.timing.totalSeconds ?? Double(bytes) / 60_000_000)
    }

    /// For a motion without a movie or a receipt to go by.
    static var unknown: WebMotionProjectFiles.CleanMark { .init(cleanedAt: Date(), bytes: 0, seconds: 5) }

    /// For a movie nobody measured: from its length.
    static func guess(for record: WebMotionClipRecord) -> WebMotionProjectFiles.CleanMark {
        let frames = Double(WebMotionRequest.frameCount(duration: record.duration, fps: record.fps))
        let pixels = Double(record.width * record.height) / Double(1_920 * 1_080)
        return .init(cleanedAt: Date(), bytes: Int64(record.duration * 8_000_000 * pixels), seconds: 1 + frames * pixels / 30)
    }
}

/// How one project file uses motion movies.
struct ProjectMotionUse: Sendable {
    static let namePrefix = Data("motion-".utf8)
    /// Every run of exactly 64 hex digits in the file.
    let mentioned: Set<String>
    /// The fingerprints of its motions, the ones it has a page for.
    private(set) var motions: Set<String> = []
    /// Movies named where no page goes with them: an ordinary clip, the media table.
    private(set) var ordinary: Set<String> = []

    /// nil when the file isn't a project's JSON (it can't be judged).
    init?(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], root["timeline"] != nil else { return nil }
        mentioned = ProjectMotionUse.digests(in: data)
        walk(root, hasPage: false)
    }

    /// Which of these movies a project file elsewhere shows as ordinary files. Hundreds of files are asked (450 of 150 MB on 2026-12-13), and
    /// most name none of them: only one that does is read closely. One that can't be read as JSON counts as showing all it names.
    static func ordinary(of movies: some Collection<String>, in data: Data) -> Set<String> {
        let named = names(in: data).intersection(movies)
        guard !named.isEmpty else { return [] }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return named }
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
            let digits = data[prefix.upperBound...].prefix(64)
            guard digits.count == 64, digits.allSatisfy(isHexDigit), data[digits.endIndex...].starts(with: Data(".mov".utf8)) else { continue }
            found.insert(String(decoding: digits, as: UTF8.self))
        }
        return found
    }

    private static func digests(in data: Data) -> Set<String> {
        data.withUnsafeBytes { bytes in
            var found: Set<String> = [], start = 0
            for index in 0...bytes.count {
                if index < bytes.count, isHexDigit(bytes[index]) { continue }
                if index - start == 64 { found.insert(String(decoding: bytes[start..<index], as: UTF8.self)) }
                start = index + 1
            }
            return found
        }
    }

    static func isHexDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (97...102).contains(byte) }
}
