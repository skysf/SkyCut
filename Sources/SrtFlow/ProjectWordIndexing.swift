import Foundation
import SrtFlowCore

// MARK: - Who writes a project's word index, and how Save As carries it (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: words reach the index only from the transcriber. Each window the harvester (generate_subtitles, transcribe,
// the receipt's transcription job) saves into this Mac's transcript cache is also merged into the word index of every open,
// saved project whose timeline uses that file, keyed by the file's content hash and bound to the project's folder as it was
// then. Reads never write words. Save As carries the files of the project's media into the new folder, filling only what a
// file already there doesn't cover (its own words are never replaced), without blocking the save on hashing.
// What it doesn't: the files and their merge (ProjectWordFile, ProjectWordStore), the transcriber (TranscriptHarvester).

enum ProjectWordIndexing {
    /// The harvester saved `entry` for the file at `url`: merge it into the word index of each open project using that file.
    @MainActor
    static func harvested(_ entry: TranscriptCacheEntry, url: URL) {
        let path = url.standardizedFileURL.path
        let projects = OpenProjects.shared.all.compactMap { project -> URL? in
            guard let document = project.documentURL else { return nil }
            let uses = project.state.allClips.contains { clip in
                EditAssetKeys.media(of: clip).map { $0.url.standardizedFileURL.path == path } == true
                    || clip.sourceURL.standardizedFileURL.path == path
            }
            return uses ? document : nil
        }
        guard !projects.isEmpty else { return }
        let words = ProjectWordFile.Entry(entry)
        Task.detached(priority: .utility) {
            guard let hash = await EditContentHashes.shared.hash(url) else { return }
            for project in projects { await ProjectWordStore.forProject(project).merge(words, hash: hash) }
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
