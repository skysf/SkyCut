import Foundation
import SrtFlowCore

// MARK: - Who writes a project's word index, and how Save As carries it (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: words reach the index only from the transcriber. Each window the harvester (generate_subtitles, transcribe,
// the receipt's transcription job) saves into this Mac's transcript cache is also merged into the word index of every open,
// saved project whose timeline uses that file, keyed by the file's content hash and bound to the project's folder as it was
// then. Reads never write words. Save As carries the files of the project's media into the new folder, merging into a file
// already there (a motion movie is immutable and skipped there; words merge).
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

    /// Save As from `old` to `new`: the word files of the timeline's media go along, merged into any already there. Blocking
    /// (reads and writes files): only on the project file writer's queue. Hashes come from memory only (no file is read whole
    /// here); a file this Mac never hashed has no words file to carry either.
    static func carry(_ state: TimelineState, from old: URL, to new: URL) {
        let source = ProjectWordStore.folder(forProject: old).standardizedFileURL.resolvingSymlinksInPath()
        let target = ProjectWordStore.forProject(new)
        guard source.path != target.folder.path else { return }
        var hashes: Set<String> = []
        for clip in state.allClips {
            guard let media = EditAssetKeys.media(of: clip), let hash = EditContentHashes.shared.known(media.url) else { continue }
            hashes.insert(hash)
        }
        for hash in hashes {
            guard let data = try? Data(contentsOf: source.appendingPathComponent("\(hash).json")),
                  let file = try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: data),
                  file.schema == ProjectWordFile.currentSchema, file.hash == hash else { continue }
            target.mergeBlocking(file)
        }
    }
}
