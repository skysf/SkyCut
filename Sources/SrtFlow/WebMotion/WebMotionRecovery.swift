import Foundation

// Restores missing generated movies without imported-media relinking or undo entries. Called on open, on runtime revalidation
// (every preview rebuild and app activation) and after going back to a saved version.
// Which movies are there is asked off the main thread, on the cache folder's queue (`WebMotionCacheFiles.queue`): the project's
// folder can be on a slow, sleeping or stuck drive, and these checks used to run on the main thread on every preview rebuild
// (docs/architecture/blocking-media-reads.md "Destination drives", docs/bugfixes/2026-11-19-drive-checks-on-main-thread.md).
// The answer is applied only to clips that are still what was looked at; a motion clip that appeared or changed meanwhile is
// looked at again.
// Movies cleaned up on purpose (`WebMotionProjectFiles.CleanMark`) are never rendered by themselves, only by `renderAgain`: the same run, each
// movie once however many clips show it, in timeline order, with progress in `WebMotionFilesStatus`. One whose page has a movie under today's
// name already (SkyCut or macOS was updated between the clean-up and the render, and an undo brought the old name back; another project beside
// this one rendered it) takes that at once.
// docs/architecture/web-motion-renderer.md, sections 15 and 17.
@MainActor
enum WebMotionRecovery {
    /// For the checks only: asked instead of the drive whether a movie is there (to slow the drive down and see where it runs).
    nonisolated(unsafe) static var existsForChecks: (@Sendable (URL) -> Bool)?

    /// The run of a document (by generation), to stop it and to wait for it.
    private static var runs: [Int: Task<Void, Never>] = [:]
    /// Documents whose movies are being cleaned up: nothing is looked up or rendered until that is over.
    private static var paused: Set<Int> = []
    /// The cleaned movies a document was last found to have, and when its Motion folder last changed: their pages are only looked up under
    /// today's name when one of the two is new.
    private static var lastCleaned: [Int: Cleaned.Looked] = [:]

    static func start(for project: VideoEditProject) {
        _ = begin(project, again: false)
    }

    /// «Render Again»: the cleaned-up movies too. Returns when they are done, stopped or failed (`WebMotionFilesStatus.failure`). Waits for a
    /// recovery already running; false when another document took this one's place meanwhile.
    @discardableResult
    static func renderAgain(_ project: VideoEditProject) async -> Bool {
        let generation = project.documentGeneration
        while project.isCurrentGeneration(generation), !Task.isCancelled {
            guard project.state.allClips.contains(where: { $0.webMotion != nil }) else { return true }
            if let run = begin(project, again: true) {
                await run.value
                return project.isCurrentGeneration(generation)
            }
            if let run = runs[generation] { await run.value } else { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        return false
    }

    /// Ends this document's recovery or «Render Again» (the helper at work is killed); returns once it is over.
    static func stop(_ project: VideoEditProject) async {
        guard let run = runs[project.documentGeneration] else { return }
        run.cancel()
        await run.value
    }

    /// While movies are cleaned up: stopped, and not started again by a preview rebuild, until `resume` has it look anew.
    static func pause(_ project: VideoEditProject) async {
        paused.insert(project.documentGeneration)
        await stop(project)
    }

    /// `generation`: the document that was paused (another one may have taken its place).
    static func resume(_ project: VideoEditProject, generation: Int) {
        paused.remove(generation)
        if project.isCurrentGeneration(generation) { start(for: project) }
    }

    private static func begin(_ project: VideoEditProject, again: Bool) -> Task<Void, Never>? {
        let generation = project.documentGeneration
        let looked = project.state.allClips.filter { $0.webMotion != nil }
        WebMotionFilesStatus.of(project).show(hasMotions: !looked.isEmpty)
        guard !looked.isEmpty else { return nil }
        let key = "recovery:\(generation)"
        guard !paused.contains(generation), WebMotionActivity.claim(key) else { return nil }
        let projectURL = project.documentURL
        let run = Task { [weak project] in
            var lookAgain = false
            defer {
                WebMotionActivity.release(key)
                runs[generation] = nil
                if lookAgain, let project { start(for: project) }
            }
            let (found, changed) = await locate(looked, projectURL: projectURL)
            guard let project, !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
            var expected = Dictionary(uniqueKeysWithValues: looked.map { ($0.id, Seen($0)) })
            var missing = repair(looked, found: found, in: project, expected: &expected)
            let now = Cleaned.Looked(records: Set(missing.cleaned.compactMap(\.webMotion)), changed: changed)
            if !now.records.isEmpty, lastCleaned[generation] != now {
                lastCleaned = lastCleaned.filter { runs[$0.key] != nil }
                lastCleaned[generation] = now
                missing.cleaned = await takeExisting(missing.cleaned, found, in: project, generation: generation, expected: &expected)
            }
            guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
            show(missing.cleaned, found, for: project)
            if again { await renderCleaned(missing.cleaned, found, in: project, generation: generation, expected: &expected) }
            await render(missing.lost, in: project, generation: generation, expected: &expected)
            guard project.isCurrentGeneration(generation) else { return }
            // What a «Render Again» left, stopped or not, is looked up anew.
            lookAgain = again || (!Task.isCancelled
                && project.state.allClips.contains { clip in clip.webMotion != nil && expected[clip.id] != Seen(clip) })
        }
        runs[generation] = run
        project.trackImportTask(run)
        return run
    }

    /// What recovery last knew of a motion clip: its source and where its movie is.
    private struct Seen: Equatable {
        var record: WebMotionClipRecord?
        var sourceURL: URL
        init(_ clip: EditClip) { (record, sourceURL) = (clip.webMotion, clip.sourceURL) }
    }

    /// Where a clip's movie is as the drive has it, and the mark of a cleaned-up one.
    private struct Found: Sendable {
        var cache: WebMotionProjectFiles.Cache
        var mark: WebMotionProjectFiles.CleanMark?
    }

    /// Each clip's movie as the drive has it (`WebMotionProjectFiles.cache`), asked on the cache folder's queue; and when that folder last changed.
    nonisolated private static func locate(_ clips: [EditClip], projectURL: URL?) async -> ([UUID: Found], Date?) {
        let exists = existsForChecks ?? WebMotionProjectFiles.onDrive
        return await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            var found: [UUID: Found] = [:]
            for clip in clips {
                guard let cache = WebMotionProjectFiles.cache(for: clip, projectURL: projectURL, exists: exists) else { continue }
                found[clip.id] = Found(cache: cache, mark: cache.cleaned ? .read(beside: cache.sourceURL) : nil)
            }
            let folder = projectURL.map(WebMotionProjectFiles.directory)
            return (found, folder.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate })
        }
    }

    /// Points the clips still as they were looked at to their carried movie (or to where a missing one belongs), as one document
    /// repair; returns those whose movie is missing, as they are now: lost ones, and the ones cleaned up on purpose.
    private static func repair(
        _ looked: [EditClip], found: [UUID: Found], in project: VideoEditProject, expected: inout [UUID: Seen]
    ) -> (lost: [EditClip], cleaned: [EditClip]) {
        var moved: [UUID: URL] = [:]
        var missing: (lost: [EditClip], cleaned: [EditClip]) = ([], [])
        for before in looked {
            guard let cache = found[before.id]?.cache, var current = project.state.clip(with: before.id), Seen(current) == Seen(before) else {
                continue
            }
            if cache.sourceURL != current.sourceURL { moved[before.id] = cache.sourceURL }
            current.sourceURL = cache.sourceURL
            expected[before.id] = Seen(current)
            if cache.cleaned { missing.cleaned.append(current) } else if cache.missing { missing.lost.append(current) }
        }
        if !moved.isEmpty {
            project.applyDocumentRepair { state in
                for (id, url) in moved { state.update(id) { $0.sourceURL = url } }
            }
        }
        return missing
    }

    private static func render(
        _ missing: [EditClip], in project: VideoEditProject, generation: Int, expected: inout [UUID: Seen]
    ) async {
        for before in missing {
            guard let record = before.webMotion, !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
            do {
                let restored = try await Restored.render(record, for: project)
                guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
                put(restored, into: [before], of: project, expected: &expected)
            } catch {
                guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
                project.notice = String(format: L10n("Motion could not be rebuilt: %@"), WebMotionUIError.message(error))
            }
        }
    }

    /// A movie rendered again, ready to take its place in the clips that show it.
    private struct Restored {
        var rendered: WebMotionCache.Rendered
        var info: MediaInfo

        @MainActor static func render(_ record: WebMotionClipRecord, for project: VideoEditProject) async throws -> Restored {
            let rendered = try await WebMotionCache.render(record, directory: WebMotionActions.cacheDirectory(for: project))
            return Restored(rendered: rendered, info: try await MediaProbe.probe(url: rendered.file, ffmpeg: nil).get())
        }
    }

    /// Only into clips that are still what was looked at; one document repair, no undo step.
    private static func put(
        _ restored: Restored, into clips: [EditClip], of project: VideoEditProject, expected: inout [UUID: Seen]
    ) {
        let same = clips.filter { before in
            guard let current = project.state.clip(with: before.id) else { return false }
            return current.webMotion == before.webMotion && current.sourceURL == before.sourceURL
        }
        guard !same.isEmpty else { return }
        project.applyDocumentRepair { state in
            for before in same {
                state.update(before.id) { clip in
                    clip.sourceURL = restored.rendered.file
                    clip.webMotion = restored.rendered.record
                    clip.info = restored.info
                }
            }
        }
        for before in same { if let clip = project.state.clip(with: before.id) { expected[before.id] = Seen(clip) } }
        // The timeline's picture reader may still hold the file that was not there.
        ThumbnailTileCache.shared.forget(restored.rendered.file)
        if project.documentURL != nil { project.saveSoon() }
    }

    // MARK: Cleaned-up movies

    /// One movie, the clips that show it, and what its mark says rendering it takes.
    private struct Cleaned {
        var clips: [EditClip]
        var mark: WebMotionProjectFiles.CleanMark

        struct Looked: Equatable {
            var records: Set<WebMotionClipRecord>
            var changed: Date?
        }
    }

    /// Each movie once, in timeline order.
    private static func movies(_ cleaned: [EditClip], _ found: [UUID: Found]) -> [Cleaned] {
        var order: [WebMotionClipRecord] = []
        var movies: [WebMotionClipRecord: Cleaned] = [:]
        for clip in cleaned.sorted(by: { $0.timelineStart < $1.timelineStart }) {
            guard let record = clip.webMotion else { continue }
            if movies[record] == nil {
                order.append(record)
                movies[record] = Cleaned(clips: [], mark: found[clip.id]?.mark ?? WebMotionFolderUse.guess(for: record))
            }
            movies[record]?.clips.append(clip)
        }
        return order.compactMap { movies[$0] }
    }

    /// Gives cleaned clips the movie their page has under today's name; returns the rest.
    private static func takeExisting(
        _ cleaned: [EditClip], _ found: [UUID: Found], in project: VideoEditProject, generation: Int, expected: inout [UUID: Seen]
    ) async -> [EditClip] {
        var taken: Set<UUID> = []
        for movie in movies(cleaned, found) {
            guard let record = movie.clips[0].webMotion,
                  let there = await WebMotionCache.existing(record, directory: WebMotionActions.cacheDirectory(for: project)),
                  let info = try? await MediaProbe.probe(url: there.file, ffmpeg: nil).get() else { continue }
            guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return cleaned }
            put(Restored(rendered: there, info: info), into: movie.clips, of: project, expected: &expected)
            taken.formUnion(movie.clips.map(\.id))
        }
        return cleaned.filter { !taken.contains($0.id) }
    }

    private static func show(_ cleaned: [EditClip], _ found: [UUID: Found], for project: VideoEditProject) {
        let movies = movies(cleaned, found), status = WebMotionFilesStatus.of(project)
        let shown = Set(cleaned.map(\.id))
        status.show(cleaned: movies.isEmpty ? nil : .init(
            movies: movies.count, seconds: movies.reduce(0) { $0 + $1.mark.seconds }, bytes: movies.reduce(0) { $0 + $1.mark.bytes },
            isEveryMotion: project.state.allClips.allSatisfy { $0.webMotion == nil || shown.contains($0.id) }))
        if movies.isEmpty { status.show(failure: nil) }
    }

    /// A page that fails doesn't stop the others; a drive without room stops the run.
    private static func renderCleaned(
        _ cleaned: [EditClip], _ found: [UUID: Found], in project: VideoEditProject, generation: Int, expected: inout [UUID: Seen]
    ) async {
        let movies = movies(cleaned, found), status = WebMotionFilesStatus.of(project)
        var failed: (count: Int, reason: String) = (0, "")
        status.show(failure: nil)
        defer {
            if project.isCurrentGeneration(generation) {
                status.show(run: nil)
                if failed.count > 0 { status.show(failure: .init(movies: failed.count, reason: failed.reason)) }
            }
        }
        for (index, movie) in movies.enumerated() {
            guard let record = movie.clips[0].webMotion, !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
            status.show(run: .init(done: index, total: movies.count, secondsLeft: movies[index...].reduce(0) { $0 + $1.mark.seconds }))
            guard await WebMotionCacheFiles.hasRoom(for: movie.mark.bytes, in: WebMotionActions.cacheDirectory(for: project)) else {
                failed = (failed.count + movies.count - index, L10n("There isn’t enough disk space."))
                return
            }
            do {
                let restored = try await Restored.render(record, for: project)
                guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
                put(restored, into: movie.clips, of: project, expected: &expected)
            } catch {
                guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
                failed = (failed.count + 1, "\(record.name): \(WebMotionUIError.message(error))")
            }
        }
    }
}
