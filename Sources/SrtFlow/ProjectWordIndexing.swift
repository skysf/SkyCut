import Foundation
import SrtFlowCore

// MARK: - Who writes a project's word index, and how Save As carries it (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: words reach the index only from the transcriber. Each window the harvester (generate_subtitles, transcribe,
// the receipt's transcription job) recognizes is also merged, alone with the words it owns (never the cached ranges around
// it), into the word index of every open, saved project whose timeline used that file when the window was read, keyed by
// the content hash of the file as it was read (a file replaced meanwhile gives none) and bound to those folders. Reads never write words. Save As carries the files of the project's media into the new folder, filling only what a
// file already there doesn't cover (its own words are never replaced), without blocking the save on hashing.
// What it doesn't: the files and their merge (ProjectWordFile, ProjectWordStore), the transcriber (TranscriptHarvester).

enum ProjectWordIndexing {
    /// Where one harvested window's words go: the folders of the open, saved projects using the file, and the version of
    /// the file, both taken before the window is read. A project opened or a file replaced while it was read gets none.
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
            let identity = await Task.detached(priority: .utility) { EditContentHashes.FileIdentity.of(url) }.value
            return Destination(url: url, projects: projects, identity: identity)
        }

        /// The window just recognized (only it, and only the words it owns) into those projects' word index, keyed by the
        /// content hash of the file as it was read; nothing when the file changed since.
        func harvested(window: SourceRange, words: [TimedWord], of entry: TranscriptCacheEntry) {
            guard !projects.isEmpty, let identity else { return }
            let fresh = ProjectWordFile.Entry(locale: entry.localeIdentifier, recognizer: entry.transcriber,
                                              configVersion: entry.configVersion, covered: [window], words: words, updatedAt: Date())
            let (url, projects) = (url, projects)
            Task.detached(priority: .utility) {
                guard let hash = await EditContentHashes.shared.hash(url, expecting: identity) else { return }
                for project in projects { await ProjectWordStore.forProject(project).merge(fresh, hash: hash) }
            }
        }
    }

    /// Save As from `old` to `new` (on the project file writer's queue, after the project file is written): the words files
    /// of the timeline's media go along, each only filling what the new folder's file doesn't cover. A file whose hash this
    /// Mac remembers goes at once, read through the old folder's queue (after any write still pending there). When the old
    /// folder holds words files for media not hashed yet, those media are hashed in the background first and follow.
    static func carry(_ state: TimelineState, from old: URL, to new: URL) {
        let source = ProjectWordStore.forProject(old), target = ProjectWordStore.forProject(new)
        guard source.folder.path != target.folder.path else { return }
        var known: Set<String> = [], later: [URL] = []
        for media in Set(state.allClips.compactMap { EditAssetKeys.media(of: $0)?.url.standardizedFileURL }) {
            guard let hash = EditContentHashes.shared.known(media) else {
                later.append(media)
                continue
            }
            known.insert(hash)
            if let file = source.readBlocking(hash) { target.fillBlocking(file) }
        }
        let present = Set(((try? FileManager.default.contentsOfDirectory(atPath: source.folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        guard !later.isEmpty, !present.subtracting(known).isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in later {
                guard let hash = await EditContentHashes.shared.hash(url), present.contains(hash),
                      let file = await source.read([hash]).files[hash] else { continue }
                await target.fill(file)
            }
        }
    }
}
