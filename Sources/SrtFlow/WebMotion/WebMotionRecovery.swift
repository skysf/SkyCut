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

    /// The run of a document (by generation), to wait for it.
    private static var runs: [Int: Task<Void, Never>] = [:]
    /// A «Render Again» that was asked for and isn't over, waiting ones included: whoever asks again joins it, and Stop ends it.
    private static var asked: [Int: Task<Bool, Never>] = [:]
    /// Documents whose movies are being cleaned up: nothing is looked up or rendered until that is over.
    private static var paused: Set<Int> = []
    /// The cleaned movies a document was last found to have, and when its Motion folder last changed: their pages are only looked up under
    /// today's name when one of the two is new.
    private static var lastCleaned: [Int: Cleaned.Looked] = [:]
    /// The movies a document was last found to lack. One that is there at the next look came back (rendered here or by another project, or
    /// installed right before a Stop): the preview is built again although nothing about the clips changed.
    private static var lastMissing: [Int: Set<URL>] = [:]
    /// Asked to look while a run was at work: it looks once more when that is over.
    private static var lookLater: Set<Int> = []

    static func start(for project: VideoEditProject) {
        _ = begin(project, again: false)
    }

    /// «Render Again»: the cleaned-up movies too. Returns when they are done, stopped or failed (`WebMotionFilesStatus.failure`). Waits for a
    /// recovery already running, and shows its bar from the click on; false when another document took this one's place meanwhile.
    @discardableResult
    static func renderAgain(_ project: VideoEditProject) async -> Bool {
        let generation = project.documentGeneration
        if let one = asked[generation] { return await one.value }
        let status = WebMotionFilesStatus.of(project)
        if let cleaned = status.cleaned { status.show(run: .init(done: 0, total: cleaned.movies, secondsLeft: cleaned.seconds)) }
        let one = Task { @MainActor () -> Bool in
            defer {
                asked[generation] = nil
                if project.isCurrentGeneration(generation) {
                    status.show(run: nil)
                    if lookLater.contains(generation) { start(for: project) }
                }
            }
            while project.isCurrentGeneration(generation), !Task.isCancelled {
                guard project.state.allClips.contains(where: { $0.webMotion != nil }) else { return true }
                if let run = begin(project, again: true) {
                    await withTaskCancellationHandler { await run.value } onCancel: { run.cancel() }
                    return project.isCurrentGeneration(generation)
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return false
        }
        asked[generation] = one
        return await one.value
    }

    /// Ends this document's «Render Again», at work or still waiting (the helper at work is killed); returns once it is over. What recovery is
    /// restoring by itself goes on.
    static func stop(_ project: VideoEditProject) async {
        guard let one = asked[project.documentGeneration] else { return }
        one.cancel()
        _ = await one.value
    }

    /// While movies are cleaned up: everything stopped, and not started again by a preview rebuild, until `resume` has it look anew.
    static func pause(_ project: VideoEditProject, generation: Int) async {
        paused.insert(generation)
        // Only what is there now: a click on Render Again during the clean-up waits for its end, and the clean-up must not wait for that.
        let (one, run) = (asked[generation], runs[generation])
        one?.cancel()
        run?.cancel()
        await run?.value
        _ = await one?.value
    }

    /// A clean-up of this project's movies is under way: no part of a shot is drawn over a movie meanwhile (code-shots plan 7.2).
    static func cleaningUp(_ project: VideoEditProject) -> Bool { paused.contains(project.documentGeneration) }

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
        guard !paused.contains(generation) else { return nil }
        guard WebMotionActivity.claim(key) else {
            // A «Render Again» comes back by itself (`renderAgain`); one more look in between would only keep it waiting.
            if !again { lookLater.insert(generation) }
            return nil
        }
        lookLater.remove(generation)
        let projectURL = project.documentURL
        let run = Task { [weak project] in
            var lookAgain = false, unsaved = false
            defer {
                WebMotionActivity.release(key)
                runs[generation] = nil
                // Closed or replaced meanwhile: nothing more for that document.
                if let project, project.isCurrentGeneration(generation) {
                    // Once for all its movies: a save takes the keyboard from the field somebody is typing in.
                    if unsaved { project.scheduleAutosave() }
                    // A «Render Again» that waits for its turn looks by itself, and goes first.
                    if again || asked[generation] == nil, lookAgain || lookLater.contains(generation) { start(for: project) }
                } else { lookLater.remove(generation) }
            }
            let (found, changed) = await locate(looked, projectURL: projectURL)
            guard let project, !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
            let revision = project.fileWriter.revision
            defer { unsaved = project.hasUnsavedChanges && project.fileWriter.revision != revision }
            var expected = Dictionary(uniqueKeysWithValues: looked.map { ($0.id, Seen($0)) })
            var missing = repair(looked, found: found, in: project, expected: &expected)
            let lacks = Set((missing.lost + missing.cleaned).map(\.sourceURL)), lacked = lastMissing[generation] ?? []
            let open = Set(OpenProjects.shared.all.map(\.documentGeneration))
            (lastMissing, lastCleaned) = (lastMissing.filter { open.contains($0.key) }, lastCleaned.filter { open.contains($0.key) })
            lastMissing[generation] = lacks
            if let back = project.state.allClips.first(where: { lacked.contains($0.sourceURL) && !lacks.contains($0.sourceURL) }) {
                project.scheduleRebuild()
                tellOthers(beside: back.sourceURL, but: project)
            }
            func records() -> Cleaned.Looked { .init(records: Set(missing.cleaned.compactMap(\.webMotion)), changed: changed) }
            if !missing.cleaned.isEmpty, lastCleaned[generation] != records() {
                missing.cleaned = await takeExisting(missing.cleaned, found, in: project, generation: generation, expected: &expected)
                // Only what wasn't found: an undo can bring back one that was, under its old name, and it has to be looked up again.
                lastCleaned[generation] = records()
            }
            guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
            // An undo or a deletion while the drive answered: only clips that are still what was looked at.
            missing.cleaned = missing.cleaned.filter { before in project.state.clip(with: before.id).map(Seen.init) == Seen(before) }
            show(missing.cleaned, found, for: project)
            if again { await renderCleaned(missing.cleaned, found, in: project, generation: generation, expected: &expected) }
            await render(missing.lost, in: project, generation: generation, expected: &expected)
            guard project.isCurrentGeneration(generation) else { return }
            // What a «Render Again» left, stopped or not, is looked up anew.
            let motions = project.state.allClips.filter { $0.webMotion != nil }
            lookAgain = again || (!Task.isCancelled && (motions.contains { expected[$0.id] != Seen($0) } || motions.count != expected.count
                || project.documentURL != projectURL))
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
                let restored = try await Restored.render(record, for: project, generation: generation)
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

        @MainActor static func render(_ record: WebMotionClipRecord, for project: VideoEditProject, generation: Int) async throws -> Restored {
            // With the method the movie was drawn with (or one below it): recovery never upgrades a movie (code-shots plan 7.7).
            let rendered = try await WebMotionCache.render(record, directory: WebMotionActions.cacheDirectory(for: project), policy: .recorded)
            let info = try await MediaProbe.probe(url: rendered.file, ffmpeg: nil).get()
            let (there, facts) = try await WebMotionActions.inCurrentFolder(rendered, info: info, project: project, generation: generation)
            return Restored(rendered: there, info: facts)
        }
    }

    /// Only into clips that are still what was looked at; one document repair, no undo step. The preview is built again also when nothing about the
    /// clips changed: what changed is that the file is there. Other open projects beside this one look for their movies, too.
    private static func put(
        _ restored: Restored, into clips: [EditClip], of project: VideoEditProject, expected: inout [UUID: Seen]
    ) {
        let same = clips.filter { before in project.state.clip(with: before.id).map(Seen.init) == Seen(before) }
        guard !same.isEmpty else { return }
        let before = project.state
        project.applyDocumentRepair { state in
            for before in same {
                state.update(before.id) { clip in
                    clip.sourceURL = restored.rendered.file
                    // Its own name and form; two clips can show one movie under different names. A recipe of parts keeps how each
                    // part draws now (drawn again on another system, it draws as it does there).
                    clip.webMotion?.provenance = restored.rendered.record.provenance
                    clip.webMotion?.parametersJSON = restored.rendered.record.parametersJSON
                    if restored.rendered.record.parts != nil { clip.webMotion?.parts = restored.rendered.record.parts }
                    clip.info = restored.info
                }
            }
        }
        // The timeline's picture reader may still hold the file that was not there.
        ThumbnailTileCache.shared.forget(restored.rendered.file)
        if project.state == before { project.scheduleRebuild() } else if project.documentURL != nil { project.noteUnsavedChange() }
        for before in same { if let clip = project.state.clip(with: before.id) { expected[before.id] = Seen(clip) } }
        lastMissing[project.documentGeneration]?.subtract(same.map(\.sourceURL))
        tellOthers(beside: restored.rendered.file, but: project)
    }

    /// A movie is there again: the other open projects that play from its folder look for theirs.
    private static func tellOthers(beside movie: URL, but project: VideoEditProject) {
        let folder = movie.deletingLastPathComponent().path
        for other in OpenProjects.shared.all where other !== project
            && other.state.allClips.contains(where: { $0.webMotion != nil && $0.sourceURL.deletingLastPathComponent().path == folder }) { start(for: other) }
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

    /// Each movie once, in timeline order: clips whose mark is the same file show the same movie, whatever they are called.
    private static func movies(_ cleaned: [EditClip], _ found: [UUID: Found]) -> [Cleaned] {
        var order: [URL] = []
        var movies: [URL: Cleaned] = [:]
        for clip in cleaned.sorted(by: { $0.timelineStart < $1.timelineStart }) {
            if movies[clip.sourceURL] == nil {
                order.append(clip.sourceURL)
                movies[clip.sourceURL] = Cleaned(clips: [], mark: found[clip.id]?.mark ?? WebMotionFolderUse.unknown)
            }
            movies[clip.sourceURL]?.clips.append(clip)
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
                  let found = await WebMotionCache.existing(record, directory: WebMotionActions.cacheDirectory(for: project)),
                  let info = try? await MediaProbe.probe(url: found.file, ffmpeg: nil).get(),
                  let there = try? await WebMotionActions.inCurrentFolder(found, info: info, project: project, generation: generation)
            else { continue }
            guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return cleaned }
            put(Restored(rendered: there.0, info: there.1), into: movie.clips, of: project, expected: &expected)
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
                let restored = try await Restored.render(record, for: project, generation: generation)
                guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
                put(restored, into: movie.clips, of: project, expected: &expected)
            } catch {
                guard !Task.isCancelled, project.isCurrentGeneration(generation) else { return }
                failed = (failed.count + 1, "\(record.name): \(WebMotionUIError.message(error))")
            }
        }
    }
}
