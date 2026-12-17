import Foundation
import SrtFlowCore

// MARK: - Who writes a project's word index, and how Save As carries it (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: words reach the index only from the transcriber. Each window the harvester (generate_subtitles, transcribe,
// the receipt's transcription job) recognizes is also merged, alone with the words it owns (never the cached ranges around
// it), into the word index of every open, saved project whose timeline used that file when the window was read, keyed by
// the content hash of the file as it was read (a file replaced meanwhile gives none) and bound to those folders. Reads never
// write words. Save As carries the files of the project's media into the new folder, filling only what a file already there
// doesn't cover, without blocking the save on hashing; once the project switched and the old folder's reservations settled
// (each window holds one there from before it is read), the old folder's files follow, merged by recognition time: what
// it recognized later replaces what was copied, and the new folder's own later words stay.
// What it doesn't: the files and their merge (ProjectWordFile, ProjectWordStore), the transcriber (TranscriptHarvester).

enum ProjectWordIndexing {
    /// Where one harvested window's words go: the folders of the open, saved projects using the file, and the version of
    /// the file, both taken before the window is read. A project opened or a file replaced while it was read gets none.
    /// Taking it reserves a write in each folder (on the main thread, where Save As moves a project), held until `release`:
    /// a Save As carries only after the words of every window read for the old file landed (Codex CXRCPT2 J).
    struct Destination: Sendable {
        let url: URL
        let projects: [URL]
        let identity: EditContentHashes.FileIdentity?

        @MainActor
        static func capture(_ url: URL) async -> Destination {
            let path = url.standardizedFileURL.path
            let projects = OpenProjects.shared.all.compactMap { project -> URL? in
                guard let document = project.documentURL else { return nil }
                let uses = project.state.allClips.contains { clip in
                    EditAssetKeys.media(of: clip).map { $0.url.standardizedFileURL.path == path } == true
                        || clip.sourceURL.standardizedFileURL.path == path
                }
                return uses ? document : nil
            }
            guard !projects.isEmpty else { return Destination(url: url, projects: [], identity: nil) }
            projects.forEach { ProjectWordStore.forProject($0).beginPending() }
            let identity = await Task.detached(priority: .utility) { EditContentHashes.FileIdentity.of(url) }.value
            return Destination(url: url, projects: projects, identity: identity)
        }

        /// The window is over (its words handed to `harvested`, or none coming): its reservation goes.
        func release() { projects.forEach { ProjectWordStore.forProject($0).endPending() } }

        /// The window just recognized (only it, and only the words it owns) into those projects' word index, keyed by the
        /// content hash of the file as it was read; nothing when the file changed since.
        func harvested(window: SourceRange, words: [TimedWord], of entry: TranscriptCacheEntry) {
            guard !projects.isEmpty, let identity else { return }
            // Stamped with the time it was recognized, and reserved in each folder before the hash is read: a write landing
            // late never erases newer words (ProjectWordRanges), and a Save As carry waits for it (Codex CXRCPT2 J).
            let fresh = ProjectWordFile.Entry(locale: entry.localeIdentifier, recognizer: entry.transcriber,
                                              configVersion: entry.configVersion, covered: [window], words: words, updatedAt: Date())
            let (url, stores) = (url, projects.map(ProjectWordStore.forProject))
            stores.forEach { $0.beginPending() }
            Task.detached(priority: .utility) {
                let hash = await EditContentHashes.shared.hash(url, expecting: identity)
                for store in stores {
                    if let hash { await store.merge(fresh, hash: hash) }
                    store.endPending()
                }
            }
        }
    }

    /// Save As from `old` to `new` (on the project file writer's queue, after the project file is written): the words files
    /// of the timeline's media go along, each only filling what the new folder's file doesn't cover. A file whose hash this
    /// Mac remembers goes at once, read through the old folder's queue (after any write queued there). When the old folder
    /// holds words files for media not hashed yet, those media are hashed in the background first and follow. Everything
    /// follows again once the project switched (`followPending`).
    static func carry(_ state: TimelineState, from old: URL, to new: URL) {
        let source = ProjectWordStore.forProject(old), target = ProjectWordStore.forProject(new)
        guard source.folder.path != target.folder.path else { return }
        var known: Set<String> = [], later: [URL] = []
        let media = Set(state.allClips.compactMap { EditAssetKeys.media(of: $0)?.url.standardizedFileURL })
        for url in media {
            guard let hash = EditContentHashes.shared.known(url) else {
                later.append(url)
                continue
            }
            known.insert(hash)
            if let file = source.readBlocking(hash) { target.fillBlocking(file) }
        }
        let present = Set(((try? FileManager.default.contentsOfDirectory(atPath: source.folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        guard !later.isEmpty, !present.subtracting(known).isEmpty else { return }
        follow(later, from: source, to: target)
    }

    /// Save As just moved the project (main thread, where every window's reservation is taken, so every window read for
    /// the old folder is known here): once, whatever was on its way at the switch, the old folder's files follow when its
    /// reservations settle, so no word ends up only there and a recognition newer than the carry's copy wins (a write that
    /// landed between the carry and the switch included: Codex CXRCPT2 J, CXRCPT3 J). The one place that waits for them.
    @MainActor
    static func followPending(_ state: TimelineState, from old: URL, to new: URL) {
        let source = ProjectWordStore.forProject(old), target = ProjectWordStore.forProject(new)
        guard source.folder.path != target.folder.path else { return }
        follow(Array(Set(state.allClips.compactMap { EditAssetKeys.media(of: $0)?.url.standardizedFileURL })), from: source, to: target)
    }

    /// In the background, once no write to `source` is on its way: each medium's words file there merges into the one in
    /// `target` by recognition time. Nothing is hashed when the old folder holds no words file.
    private static func follow(_ media: [URL], from source: ProjectWordStore, to target: ProjectWordStore) {
        Task.detached(priority: .utility) {
            await source.settled()
            let names = (try? FileManager.default.contentsOfDirectory(atPath: source.folder.path)) ?? []
            guard names.contains(where: { $0.hasSuffix(".json") }) else { return }
            for url in media {
                guard let hash = await EditContentHashes.shared.hash(url), let file = await source.read([hash]).files[hash] else { continue }
                await target.merge(file)
            }
        }
    }
}
