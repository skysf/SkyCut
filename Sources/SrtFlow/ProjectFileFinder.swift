import CoreServices
import Foundation

// MARK: - The project files of this Mac, as far as they can be found
//
// Owns: one list from four places: Spotlight (about 450 files in half a second), the recent projects, SkyCut's saved versions, and the folders
// around a given project, for a drive Spotlight doesn't index; and for each whether macOS might ask the person before SkyCut may read it
// (Documents, the Desktop, Downloads, iCloud, other drives). Finding never makes it ask.
// Does not own: what is in them (WebMotionFolderUse). Blocks its thread: only on a background queue.

enum ProjectFileFinder {
    struct Found: Sendable {
        var url: URL
        /// It lies in one of those places and the project this is for does not: reading it might put a question on the screen.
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
        let place = askedPlace(folder.standardizedFileURL.path)
        var seen: Set<String> = []
        return (recent + (spotlightForChecks ?? spotlight)() + below(ProjectVersionStore.root, levels: 2) + below(top, levels: 3))
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
            .map { url in
                let its = askedPlace(url.standardizedFileURL.path)
                return Found(url: url, mightAsk: its != nil && its != place)
            }
    }

    /// The places macOS protects with a question of their own; nil for anywhere else.
    private static func askedPlace(_ path: String) -> String? {
        let mine = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers", "Library/Group Containers"]
            .first { path.hasPrefix("\(NSHomeDirectory())/\($0)/") }
        return mine ?? (path.hasPrefix("/Volumes/") ? "/Volumes" : nil)
    }

    private static func spotlight() -> [URL] {
        let text = [VideoEditProjectFile.fileExtension, VideoEditProjectFile.legacyFileExtension]
            .map { "kMDItemFSName == '*.\($0)'c" }.joined(separator: " || ")
        guard let query = MDQueryCreate(nil, text as CFString, nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let raw = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            return (MDItemCopyAttribute(item, kMDItemPath) as? String).map { URL(fileURLWithPath: $0) }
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
