import Darwin
import Foundation

// MARK: - Clean Up Motion Files: what goes, what it frees, and doing it
//
// Owns: the survey behind the dialog (and the AI's question), the refusals, and the deletion: for good, not to the Trash (which frees
// nothing). Each motion of the cleaned projects gets a mark first (`CleanMark`), then its movie goes; a movie that can't be deleted loses the
// mark again. The small files beside it (page, parameters, receipt) stay.
//   - Without the other projects: everything no other project beside this one uses; renders nobody uses only while no other project of the
//     folder is open (its undo history may name them). With them: everything.
//   - Never: a movie some project uses as an ordinary file, anything that isn't SkyCut's own (`WebMotionFolderUse`).
//   - Only for the project and the folder the survey was about, and only what it listed and what still may go when it is done: the folder is
//     looked at again, the open projects once more before each deletion, and each file must still be the one that was listed.
//   - A project the dialog didn't name, or that wasn't ticked, is left alone altogether: nothing it uses goes or is marked, and what it is
//     rendering goes on.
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
        /// The open project it is (short id), if any.
        var open: String?
        var isOpen: Bool { open != nil }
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
        /// Every other project beside this one, also those without web motion.
        var others: [Other]
        /// The ones the box names. Ticking it is a yes for these and nobody else.
        var sharing: [Other] { others.filter { !$0.movies.isEmpty } }
        /// Used by some project as an ordinary file: they stay.
        var ordinary: Set<String>
        /// This Mac's macOS or fonts differ from when this project's motions were made.
        var changed = false

        /// What would go.
        func goes(includingOthers: Bool) -> Set<String> { goes(ticked: includingOthers ? Set(sharing.map(\.url)) : []) }

        /// What may go when these others are cleaned up with it; everybody else keeps what they use, and an open one's undo history may name
        /// renders nobody uses now.
        func goes(ticked: Set<URL>) -> Set<String> {
            let spared = others.filter { !ticked.contains($0.url) }
            let gone = Set(movies.keys).subtracting(ordinary).subtracting(spared.flatMap(\.movies))
            guard spared.contains(where: \.isOpen) else { return gone }
            return gone.intersection(others.reduce(into: mine) { $0.formUnion($1.movies) })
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
        let recent = RecentProjects.known, records = project.state.allClips.compactMap(\.webMotion)
        return try await MediaReadQueue.run(on: WebMotionFolderUse.queue) {
            Result {
                var survey = try look(url, open: open, recent: recent)
                let versions = WebMotionEnvironment.versions
                survey.changed = records.contains { !WebMotionEnvironment.warnings(for: $0, versions: versions).isEmpty }
                return survey
            }
        }.get()
    }

    /// What an open project uses right now: its file may be two seconds behind, or not exist yet.
    struct OpenUse: Sendable {
        var id: String
        var url: URL?
        var fingerprints: Set<String>
        /// Movies it shows as ordinary files, or did since it was opened (its media table keeps them for an undo).
        var ordinary: Set<String>
        /// Where its motions play from: before its first save, or opened without its own folder, that can be another film's.
        var playing: Set<URL>

        @MainActor init(_ project: VideoEditProject) {
            (id, url) = (project.shortID, project.documentURL)
            let clips = project.state.allClips
            fingerprints = Set(clips.compactMap { $0.webMotion?.provenance?.fingerprint })
            playing = Set(clips.filter { $0.webMotion != nil }.map(\.sourceURL))
            let media = clips.filter { $0.webMotion == nil }.map(\.sourceURL.lastPathComponent) + project.mediaRecords.keys.map { ($0 as NSString).lastPathComponent }
            ordinary = Set(media.compactMap(WebMotionProjectFiles.fingerprint))
        }

        func isOf(_ file: URL) -> Bool { url.map { ProjectFileIdentity.same($0, file) } ?? false }

        /// The movies of a Motion folder it needs now. A film of another folder that has the same motion has a movie of its own.
        func needs(in folder: URL) -> Set<String> {
            let here = folder.standardizedFileURL.path
            if let url, WebMotionProjectFiles.directory(for: url).standardizedFileURL.path == here { return ordinary.union(fingerprints) }
            return ordinary.union(playing.filter { $0.deletingLastPathComponent().standardizedFileURL.path == here }
                .compactMap { WebMotionProjectFiles.fingerprint(ofMovie: $0.lastPathComponent) })
        }
    }

    nonisolated private static func look(_ project: URL, open: [OpenUse], recent: [URL]) throws -> Survey {
        let folder = WebMotionProjectFiles.directory(for: project), home = project.deletingLastPathComponent()
        let report = WebMotionFolderUse.report(folder: folder, elsewhere: ProjectFileFinder.everywhere(recent: recent, around: home))
        if let file = report.unreadable.first {
            throw Refusal(message: String(format: L10n("“%@” in the same folder can’t be read, so SkyCut can’t tell which movies it uses. Nothing was deleted."),
                                          file.lastPathComponent))
        }
        func openUse(_ url: URL) -> OpenUse? { open.first { $0.isOf(url) } }
        let own = report.beside.first { ProjectFileIdentity.same($0.key, project) }?.value, now = openUse(project)?.fingerprints ?? []
        let others = report.beside.filter { !ProjectFileIdentity.same($0.key, project) }.map { url, use in
            let open = openUse(url), now = open?.fingerprints ?? []
            return Other(url: url, movies: use.mentioned.union(now).intersection(report.movies.keys), motions: use.motions.union(now), open: open?.id)
        }
        return Survey(project: project, folder: folder, movies: report.movies,
                      mine: (own?.mentioned ?? []).union(now).intersection(report.movies.keys), motions: (own?.motions ?? []).union(now),
                      others: others.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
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
        let others = includingOthers ? survey.sharing : [], ticked = Set(others.map(\.url)), ids = Set(others.compactMap(\.open))
        let cleaned = OpenProjects.shared.all.filter { $0 === project || ids.contains($0.shortID) }.map { ($0, $0.documentGeneration) }
        func stillTheSame() throws {
            try refuseWhileBusy(affected(survey.folder))
            guard cleaned.contains(where: { $0.0 === project }), cleaned.allSatisfy({ $0.isCurrentGeneration($1) }), project.documentURL == survey.project else {
                throw Refusal(message: L10n("The project was moved or replaced meanwhile. Nothing was deleted."))
            }
        }
        try stillTheSame()
        for (open, generation) in cleaned { await WebMotionRecovery.pause(open, generation: generation) }
        defer {
            // Each looks for its movies anew (the bar appears) and builds its preview again, which lets go of the deleted files.
            for (open, generation) in cleaned {
                WebMotionRecovery.resume(open, generation: generation)
                open.scheduleRebuild(immediately: true)
            }
        }
        try stillTheSame()
        let now = try await self.survey(project)
        try stillTheSame()
        // Listed, still free, and still the very file that was listed.
        let gone = now.goes(ticked: ticked).intersection(survey.goes(includingOthers: includingOthers)).filter { now.movies[$0]?.file == survey.movies[$0]?.file }
        let spared = now.others.filter { !ticked.contains($0.url) }.reduce(into: Set<String>()) { $0.formUnion($1.motions) }
        let motions = now.others.filter { ticked.contains($0.url) }.reduce(into: now.motions) { $0.formUnion($1.motions) }.subtracting(spared)
        /// What the open projects need at this moment: reading the drive takes a while, and so does each deletion on a slow one.
        func needed() -> Set<String> {
            OpenProjects.shared.all.map(OpenUse.init).reduce(into: []) { all, open in
                all.formUnion(cleaned.contains { $0.0.shortID == open.id } ? open.ordinary : open.needs(in: survey.folder))
            }
        }
        var outcome = Outcome()
        for fingerprint in gone.sorted() {
            guard let movie = now.movies[fingerprint], cleaned.allSatisfy({ $0.isCurrentGeneration($1) }), project.documentURL == survey.project,
                  !needed().contains(fingerprint) else { continue }
            let marks = motions.contains(fingerprint)
            switch await MediaReadQueue.run(on: WebMotionCacheFiles.queue, { delete(movie, marks: marks) }) {
            case .deleted: (outcome.movies, outcome.bytes) = (outcome.movies + 1, outcome.bytes + movie.bytes)
            case .failed: outcome.failed += 1
            case .kept: break
            }
        }
        let missing = motions.filter { now.movies[$0] == nil }.subtracting(needed())
        await MediaReadQueue.run(on: WebMotionCacheFiles.queue) { for fingerprint in missing { markMissing(fingerprint, in: now.folder) } }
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

    private enum Deletion: Sendable { case deleted, failed, kept }

    /// Runs on the cache queue. The mark first, then the movie; a movie that can't be deleted loses it again.
    nonisolated private static func delete(_ movie: WebMotionFolderUse.Movie, marks: Bool) -> Deletion {
        guard !FileManager.default.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: movie.url).path) else { return .kept }
        if marks, (try? movie.mark.write(beside: movie.url)) == nil { return .failed }
        do {
            try deleteMovie(movie)
            return .deleted
        } catch where !FileManager.default.fileExists(atPath: movie.url.path) {
            return .kept   // Another clean-up took it first: the mark is right.
        } catch {
            if marks { WebMotionProjectFiles.CleanMark.remove(beside: movie.url) }
            return .failed
        }
    }

    /// A motion whose movie was missing already: without a mark recovery would go on filling the folder.
    nonisolated private static func markMissing(_ fingerprint: String, in folder: URL) {
        let movie = folder.appendingPathComponent("motion-\(fingerprint).mov")
        guard WebMotionProjectFiles.isFingerprint(fingerprint), !FileManager.default.fileExists(atPath: movie.path),
              WebMotionProjectFiles.CleanMark.read(beside: movie) == nil else { return }
        var mark = WebMotionFolderUse.unknown
        mark.seconds = WebMotionFolderUse.receipt(beside: movie)?.timing.totalSeconds ?? mark.seconds
        try? mark.write(beside: movie)
    }

    /// For the checks only: throwing makes this deletion fail as a locked or unplugged drive would.
    nonisolated(unsafe) static var beforeDeleteForChecks: (@Sendable (URL) throws -> Void)?

    /// The one way a movie is deleted (checks/web-motion-wiring.sh): by the clean-up and by WebMotionUnusedRenders, on the cache queue, and only
    /// while it is still the file that was looked at and no project has put its keep mark beside it.
    nonisolated static func deleteMovie(_ movie: WebMotionFolderUse.Movie) throws {
        dispatchPrecondition(condition: .notOnQueue(.main))
        try beforeDeleteForChecks?(movie.url)
        guard WebMotionFolderUse.FileID.of(movie.url) == movie.file,
              !FileManager.default.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: movie.url).path) else { throw CocoaError(.fileWriteUnknown) }
        guard unlink(movie.url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
