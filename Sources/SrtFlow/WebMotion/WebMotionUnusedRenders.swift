import AppKit
import Foundation

// MARK: - Renders nobody uses any more go when their project closes
//
// Owns: when that is looked at, and the silent deletion. Every changed word or colour of a motion makes a new movie, because undo needs the old
// one; once the document is really gone (its file written, its undo history with it), what no project file beside the folder mentions is
// waste (on 2026-12-13: 10 of 34 GB in two films). No mark is left: going back to a saved version renders its movies again.
//   - Put off while another open project uses the folder, while an export or an AI job runs (it may hold an older state of the project) and while
//     another SkyCut runs (release and Beta side by side): the folder is remembered and looked at after the next launch, if not at a close before.
//   - Quitting does nothing itself, so it never waits for a drive: the folders open then are remembered the same way.
//   - Nothing goes from a folder without a project file beside it (somebody moved the film), and nobody is bothered: a project file macOS might
//     ask the person about, or on another drive, is not touched (`quietly`), and while there is one nothing goes silently.
// Does not own: what is unused (WebMotionFolderUse), a window that only went to the background (its project stays open).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17.

@MainActor
enum WebMotionUnusedRenders {
    private static let key = "webMotionFoldersToTidy"
    /// For the checks: the last run, to wait for it.
    private(set) static var lastRun: Task<Void, Never>?

    /// The document at `project` was closed; its file is written.
    static func projectClosed(_ project: URL?, _ defaults: UserDefaults = .standard) {
        guard let project else { return }
        lastRun = Task { await look(at: [WebMotionProjectFiles.directory(for: project)], defaults) }
    }

    /// Quit, after every project was settled.
    static func rememberAtQuit(_ defaults: UserDefaults = .standard) {
        remember(OpenProjects.shared.all.compactMap(\.documentURL).map { WebMotionProjectFiles.directory(for: $0).path }, defaults)
    }

    private static func remember(_ folders: [String], _ defaults: UserDefaults) {
        let waiting = Set(defaults.stringArray(forKey: key) ?? []).union(folders)
        if !waiting.isEmpty { defaults.set(waiting.sorted(), forKey: key) }
    }

    /// Well after the launch, when the projects the person works on are open again (those folders wait for their next close).
    static func startAfterLaunch(_ defaults: UserDefaults = .standard, delay: TimeInterval = 30) {
        guard let waiting = defaults.stringArray(forKey: key), !waiting.isEmpty else { return }
        lastRun = Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            // Only these: a project may have been closed during the wait.
            defaults.set((defaults.stringArray(forKey: key) ?? []).filter { !waiting.contains($0) }, forKey: key)
            await look(at: waiting.map { URL(fileURLWithPath: $0, isDirectory: true) }, defaults)
        }
    }

    private static func look(at folders: [URL], _ defaults: UserDefaults) async {
        var later: [String] = []
        for folder in folders {
            guard mayLook(at: folder) else {
                later.append(folder.path)
                continue
            }
            let recent = RecentProjects.known
            let unused = await MediaReadQueue.run(on: WebMotionFolderUse.queue) { unused(in: folder, recent: recent) }
            guard !unused.isEmpty else { continue }
            // Asked again: a project of the folder may have been opened meanwhile.
            guard mayLook(at: folder) else {
                later.append(folder.path)
                continue
            }
            for (fingerprint, movie) in unused where !needed(in: folder).contains(fingerprint) {
                await MediaReadQueue.run(on: WebMotionCacheFiles.queue) { try? WebMotionCleanup.deleteMovie(movie) }
            }
            await WebMotionCleanup.letGo(of: unused.values.map(\.url))
        }
        remember(later, defaults)
    }

    /// What is open says what it uses, saved or not: asked again before each deletion.
    private static func needed(in folder: URL) -> Set<String> {
        OpenProjects.shared.all.map(WebMotionCleanup.OpenUse.init).reduce(into: []) { $0.formUnion($1.needs(in: folder)) }
    }

    private static func mayLook(at folder: URL) -> Bool {
        let isOpen = OpenProjects.shared.all.contains { project in
            project.documentURL.map { WebMotionProjectFiles.directory(for: $0).standardizedFileURL.path == folder.standardizedFileURL.path } ?? false
        }
        return !isOpen && !VideoEditExporter.shared.isExporting && AIJobs.shared.running.isEmpty && !anotherSkyCutRuns
    }

    /// For the checks only: whether another SkyCut runs (the person's own one usually does on a developer's Mac).
    static var anotherRunsForChecks: Bool?

    private static var anotherSkyCutRuns: Bool {
        if let anotherRunsForChecks { return anotherRunsForChecks }
        return MoveToApplicationsOffer.shippingBundleIdentifiers.contains { identifier in
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains { $0 != .current }
        }
    }

    /// Nothing when there is no project file beside the folder, or not everything could be read. The rest of this Mac is searched only when
    /// something is unused here.
    nonisolated private static func unused(in folder: URL, recent: [URL]) -> [String: WebMotionFolderUse.Movie] {
        func candidates(_ elsewhere: [ProjectFileFinder.Found]) -> [String: WebMotionFolderUse.Movie] {
            let report = WebMotionFolderUse.report(folder: folder, elsewhere: elsewhere, quietly: true)
            guard !report.beside.isEmpty, report.unreadable.isEmpty, report.unasked == 0 else { return [:] }
            let used = report.beside.values.reduce(into: report.ordinary) { $0.formUnion($1.mentioned) }
            return report.movies.filter { !used.contains($0.key) }
        }
        guard !candidates([]).isEmpty else { return [:] }
        let home = folder.deletingLastPathComponent().deletingLastPathComponent()
        return candidates(ProjectFileFinder.everywhere(recent: recent, around: home))
    }
}
