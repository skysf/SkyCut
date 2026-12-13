import CoreServices
import Foundation

// MARK: - The project files of this Mac, as far as they can be found
//
// Owns: one list from four places: Spotlight (about 450 files in half a second), the recent projects, SkyCut's saved versions, and the folders
// around a given project, for a drive Spotlight doesn't index; and for each whether macOS might ask the person before SkyCut may read it
// (Documents, the Desktop, Downloads, iCloud, other drives), or a sleeping drive might have to wake up. Finding does neither: it goes by the path.
// Does not own: what is in them (WebMotionFolderUse). Blocks its thread: only on a background queue.

enum ProjectFileFinder {
    struct Found: Sendable {
        var url: URL
        /// It lies in one of those places, and neither the project this is for nor a recent one does: reading it might put a question on the
        /// screen. (Where somebody opened and saved a project, macOS has asked already.) On another drive than the project's: always.
        var mightAsk: Bool
    }

    /// For the checks only: their own files instead of this Mac's.
    nonisolated(unsafe) static var spotlightForChecks: (@Sendable () -> [URL])?

    /// - Parameters:
    ///   - recent: the recent projects (asked on the main thread by the caller).
    ///   - folder: a project's own folder. Three levels below the folder above it are searched, or below itself when that would be somebody's
    ///     whole home folder or every drive.
    static func everywhere(recent: [URL], around folder: URL) -> [Found] {
        let above = folder.deletingLastPathComponent().standardizedFileURL
        let top = ["/", "/Users", "/Volumes", NSHomeDirectory()].contains(above.path) ? folder : above
        let own = askedPlace(folder.standardizedFileURL.path + "/")
        let answered = Set(recent.compactMap { askedPlace($0.path) }.filter { !$0.hasPrefix("Volumes/") })
        var seen: Set<String> = []
        return (recent + (spotlightForChecks ?? spotlight)() + below(ProjectVersionStore.root, levels: 2) + below(top, levels: 3))
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
            .map { url in Found(url: url, mightAsk: askedPlace(url.path).map { $0 != own && !answered.contains($0) } ?? false) }
    }

    /// The places macOS protects with a question of their own; nil for anywhere else.
    private static func askedPlace(_ path: String) -> String? {
        let mine = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers", "Library/Group Containers"]
            .first { path.hasPrefix("\(NSHomeDirectory())/\($0)/") }
        guard mine == nil, path.hasPrefix("/Volumes/") else { return mine }
        return path.split(separator: "/").prefix(2).joined(separator: "/")
    }

    private static func spotlight() -> [URL] {
        let text = [VideoEditProjectFile.fileExtension, VideoEditProjectFile.legacyFileExtension]
            .map { "kMDItemFSName == '*.\($0)'c" }.joined(separator: " || ")
        guard let query = MDQueryCreate(nil, text as CFString, nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let raw = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            // Said to be no folder: asked otherwise, URL would look, and wake a drive up.
            return (MDItemCopyAttribute(item, kMDItemPath) as? String).map { URL(fileURLWithPath: $0, isDirectory: false) }
        }
    }

    /// Project files up to `levels` folders down; at most 20,000 entries are looked at.
    private static func below(_ folder: URL, levels: Int) -> [URL] {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var found: [URL] = [], looked = 0
        for case let url as URL in walk {
            looked += 1
            if looked > 20_000 { break }
            if walk.level >= levels { walk.skipDescendants() }
            if VideoEditProjectFile.isProjectFile(url) { found.append(url) }
        }
        return found
    }
}
