import Foundation

// MARK: - Clean Up Motion Files: what goes, what it frees, and doing it
//
// Owns: the survey behind the dialog (and the AI's question), the refusals, and the deletion: for good, not to the Trash (which frees
// nothing). Each motion of the cleaned projects gets a mark first (`CleanMark`), then its movie goes; a movie that can't be deleted loses the
// mark again. The small files beside it (page, parameters, receipt) stay.
//   - Without the other projects: everything no other project beside this one uses; renders nobody uses only while no other project of the
//     folder is open (its undo history may name them). With them: everything.
//   - Never: a movie some project uses as an ordinary file, anything that isn't SkyCut's own (`WebMotionFolderUse`).
//   - Only what the survey listed and what still may go when it is done (the folder is looked at again).
// Does not own: who uses what (WebMotionFolderUse), rendering again (WebMotionRecovery), the dialog (WebMotionCleanupSheet), the AI's
// question (AIFileTools). Never an undo step: the project's file doesn't change.
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17.

@MainActor
enum WebMotionCleanup {
    struct Refusal: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// Another project beside this one.
    struct Other: Equatable, Sendable, Identifiable {
        var url: URL
        /// The movies in the folder it uses.
        var movies: Set<String>
        /// Its motions, with or without a movie.
        var motions: Set<String>
        var isOpen: Bool
        var id: String { url.path }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    struct Survey: Equatable, Sendable {
        var project: URL
        var folder: URL
        var movies: [String: WebMotionFolderUse.Movie]
        /// What this project uses of them, and its motions, with or without a movie.
        var mine: Set<String>
        var motions: Set<String>
        var others: [Other]
        /// Used by some project as an ordinary file: they stay.
        var ordinary: Set<String>

        /// What would go.
        func goes(includingOthers: Bool) -> Set<String> {
            let theirs = others.reduce(into: Set<String>()) { $0.formUnion($1.movies) }
            let unused = Set(movies.keys).subtracting(mine).subtracting(theirs)
            var gone = Set(movies.keys).subtracting(ordinary)
            if !includingOthers {
                gone.subtract(theirs)
                if others.contains(where: \.isOpen) { gone.subtract(unused) }
            }
            return gone
        }

        func freed(includingOthers: Bool) -> Int64 {
            goes(includingOthers: includingOthers).reduce(0) { $0 + (movies[$1]?.bytes ?? 0) }
        }

        /// Rendering again what the cleaned projects need.
        func secondsToRender(includingOthers: Bool) -> Double {
            let needed = includingOthers ? others.reduce(into: mine) { $0.formUnion($1.movies) } : mine
            return goes(includingOthers: includingOthers).intersection(needed).reduce(0) { $0 + (movies[$1]?.mark.seconds ?? 0) }
        }
    }

    struct Outcome: Equatable, Sendable {
        var movies = 0
        var bytes: Int64 = 0
        /// Movies that could not be deleted.
        var failed = 0
    }

    // MARK: Looking

    /// Refuses at once while an export or an AI is at work, before anybody is asked.
    static func survey(_ project: VideoEditProject) async throws -> Survey {
        guard let url = project.documentURL else { throw Refusal(message: L10n("Save the project first.")) }
        try refuseWhileBusy(affected(WebMotionProjectFiles.directory(for: url)))
        let open = OpenProjects.shared.all.map(OpenUse.init)
        let recent = RecentProjects.known
        return try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result { try look(url, open: open, recent: recent) }
        }.get()
    }

    /// What an open project uses right now: its file may be two seconds behind, or not exist yet.
    struct OpenUse: Sendable {
        var url: URL?
        var fingerprints: Set<String>
        /// Movies it shows as ordinary files.
        var ordinary: Set<String>

        @MainActor init(_ project: VideoEditProject) {
            url = project.documentURL
            let clips = project.state.allClips
            fingerprints = Set(clips.compactMap { $0.webMotion?.provenance?.fingerprint })
            ordinary = Set(clips.filter { $0.webMotion == nil }.compactMap { WebMotionFolderUse.fingerprint(ofMovie: $0.sourceURL.lastPathComponent) })
        }

        func isOf(_ file: URL) -> Bool { url.map { ProjectFileIdentity.same($0, file) } ?? false }
    }

    nonisolated private static func look(_ project: URL, open: [OpenUse], recent: [URL]) throws -> Survey {
        let folder = WebMotionProjectFiles.directory(for: project), home = project.deletingLastPathComponent()
        let report = WebMotionFolderUse.report(folder: folder, elsewhere: ProjectFileFinder.everywhere(recent: recent, around: home))
        if let file = report.unreadable.first {
            throw Refusal(message: String(format: L10n("“%@” in the same folder can’t be read, so SkyCut can’t tell which movies it uses. Nothing was deleted."),
                                          file.lastPathComponent))
        }
        func openUse(_ url: URL) -> Set<String>? { open.first { $0.isOf(url) }?.fingerprints }
        let own = report.beside.first { ProjectFileIdentity.same($0.key, project) }?.value, now = openUse(project) ?? []
        let others = report.beside.filter { !ProjectFileIdentity.same($0.key, project) }.map { url, use in
            let now = openUse(url)
            return Other(url: url, movies: use.mentioned.union(now ?? []).intersection(report.movies.keys), motions: use.motions.union(now ?? []),
                         isOpen: now != nil)
        }
        return Survey(project: project, folder: folder, movies: report.movies,
                      mine: (own?.mentioned ?? []).union(now).intersection(report.movies.keys), motions: (own?.motions ?? []).union(now),
                      others: others.filter { !$0.movies.isEmpty }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                      ordinary: open.reduce(into: report.ordinary) { $0.formUnion($1.ordinary) })
    }

    // MARK: Doing

    /// The open projects beside a folder.
    private static func affected(_ folder: URL) -> [VideoEditProject] {
        OpenProjects.shared.all.filter { open in
            open.documentURL.map { WebMotionProjectFiles.directory(for: $0).standardizedFileURL == folder.standardizedFileURL } ?? false
        }
    }

    /// Deletes what `survey` listed and still may go.
    static func clean(_ project: VideoEditProject, _ survey: Survey, includingOthers: Bool) async throws -> Outcome {
        let affected = affected(survey.folder)
        try refuseWhileBusy(affected)
        let generations = affected.map(\.documentGeneration)
        for open in affected { await WebMotionRecovery.pause(open) }
        defer {
            // Each looks for its movies anew (the bar appears) and builds its preview again, which lets go of the deleted files.
            for (open, generation) in zip(affected, generations) {
                WebMotionRecovery.resume(open, generation: generation)
                open.scheduleRebuild(immediately: true)
            }
        }
        let now = try await self.survey(project)
        try refuseWhileBusy(affected)
        let gone = now.goes(includingOthers: includingOthers).intersection(survey.goes(includingOthers: includingOthers))
        let motions = includingOthers ? now.others.reduce(into: now.motions) { $0.formUnion($1.motions) } : now.motions
        let outcome = await MediaReadQueue.run(on: WebMotionCacheFiles.queue) { delete(gone, marking: motions, in: now) }
        await letGo(of: gone.compactMap { now.movies[$0]?.url })
        return outcome
    }

    /// Whoever still has a deleted file open keeps its space taken: the app's readers of pictures and tracks forget it. The preview of an open
    /// project lets go when it is built again.
    static func letGo(of movies: [URL]) async {
        for url in movies {
            ThumbnailTileCache.shared.forget(url)
            MediaAssetCache.forget(url)
            await ClipThumbnailCache.shared.forget(url)
        }
    }

    /// An export reads the movies, an AI's job may hold an older state of the project.
    private static func refuseWhileBusy(_ projects: [VideoEditProject]) throws {
        let jobs = AIJobs.shared.running
        if VideoEditExporter.shared.isExporting || jobs.contains(where: { $0.kind == .export }) {
            throw Refusal(message: L10n("A video is being exported. Clean up when it is done."))
        }
        let ids = Set(projects.map(\.shortID))
        if jobs.contains(where: { $0.project.map(ids.contains) ?? false }) {
            throw Refusal(message: L10n("An AI is working on this project. Clean up when it is done."))
        }
    }

    nonisolated private static func delete(_ gone: Set<String>, marking motions: Set<String>, in survey: Survey) -> Outcome {
        var outcome = Outcome()
        for fingerprint in gone.sorted() {
            guard let movie = survey.movies[fingerprint] else { continue }
            let marks = motions.contains(fingerprint)
            if marks, (try? movie.mark.write(beside: movie.url)) == nil {
                outcome.failed += 1
                continue
            }
            do {
                try deleteMovie(movie.url)
                outcome.movies += 1
                outcome.bytes += movie.bytes
            } catch where !FileManager.default.fileExists(atPath: movie.url.path) {
                // Another clean-up took it first: the mark is right.
            } catch {
                outcome.failed += 1
                if marks { WebMotionProjectFiles.CleanMark.remove(beside: movie.url) }
            }
        }
        // A motion whose movie was missing already: without a mark recovery would go on filling the folder.
        for fingerprint in motions where survey.movies[fingerprint] == nil {
            let movie = survey.folder.appendingPathComponent("motion-\(fingerprint).mov")
            guard WebMotionFolderUse.fingerprint(ofMovie: movie.lastPathComponent) != nil, !FileManager.default.fileExists(atPath: movie.path),
                  WebMotionProjectFiles.CleanMark.read(beside: movie) == nil else { continue }
            var mark = WebMotionFolderUse.unknown
            mark.seconds = WebMotionFolderUse.receipt(beside: movie)?.timing.totalSeconds ?? mark.seconds
            try? mark.write(beside: movie)
        }
        return outcome
    }

    /// For the checks only: throwing makes this deletion fail as a locked or unplugged drive would.
    nonisolated(unsafe) static var beforeDeleteForChecks: (@Sendable (URL) throws -> Void)?

    /// The one way a movie is deleted (checks/web-motion-wiring.sh): by the clean-up and by WebMotionUnusedRenders, on the cache queue.
    nonisolated static func deleteMovie(_ url: URL) throws {
        try beforeDeleteForChecks?(url)
        try FileManager.default.removeItem(at: url)
    }
}
