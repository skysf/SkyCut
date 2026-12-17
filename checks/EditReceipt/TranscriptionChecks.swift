import Foundation
import SrtFlowCore
@testable import SrtFlow

// Words reach the index only as fresh recognition of the very file (Codex CXRCPT1 finding 2, S2; edit-receipt.md "Media
// identity" and "The word index"):
// - the receipt's own transcription is trusted: the per-Mac cache's coverage never counts, every range asked for is
//   recognized again (TranscriptWindowPlan, the harvester's one rule); an ordinary run still skips what the cache covers;
// - a harvested window goes alone (never the cached ranges around it) to the projects that used the file when it was read,
//   under the hash of the file as it was read; a file replaced meanwhile gives nothing.
// The recognizer itself needs a speech model (macOS 26), which checks never download: its run is in the manual list.

@MainActor
func runTranscriptionChecks(_ checks: Checks, media: Media) async throws {
    let asked = [SourceRange(start: 0, end: 9)], cachedAll = [SourceRange(start: 0, end: 9)]
    let ordinary = TranscriptWindowPlan.windows(desired: asked, cached: cachedAll, trusted: false, assetEnd: 9, maxDuration: 120)
    let trusted = TranscriptWindowPlan.windows(desired: asked, cached: cachedAll, trusted: true, assetEnd: 9, maxDuration: 120)
    checks.require(ordinary.isEmpty, "an ordinary run recognizes nothing the cache already covers")
    checks.require(trusted == [SourceRange(start: 0, end: 9)], "the receipt's trusted run recognizes every range asked for (\(trusted))")

    let folder = media.work.appendingPathComponent("harvest", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("talk harvested.mov")
    try? FileManager.default.removeItem(at: file)
    try FileManager.default.copyItem(at: media.talk, to: file)
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: file, sourceDuration: 9, timelineStart: 0, info: media.talkInfo)]
    let project = try makeProject("Harvest.skycut", in: folder, state: state)
    defer { _ = OpenProjects.shared.close(project) }
    let words = folder.appendingPathComponent("SkyCut/Words/\(try media.talkHash).json")
    try? FileManager.default.removeItem(at: words)

    // The cache entry knows 0–9 s; only the window just recognized (1–2 s) and its word go to the index.
    let cached = TranscriptCacheEntry(fingerprint: "f", localeIdentifier: "en-US", transcriber: "t", configVersion: 1,
                                      covered: cachedAll, words: [TimedWord(text: "old", start: 5, end: 5.4)])
    let destination = await ProjectWordIndexing.Destination.capture(file)
    checks.require(destination.projects.map(\.standardizedFileURL) == [project.documentURL?.standardizedFileURL].compactMap { $0 }
                   && destination.identity != nil, "a window's destination is the project using the file, with the file's identity")
    destination.harvested(window: SourceRange(start: 1, end: 2), words: [TimedWord(text: "fresh", start: 1.2, end: 1.5)], of: cached)
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: words.path) { try await Task.sleep(nanoseconds: 50_000_000) }
    let stored = try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: Data(contentsOf: words)).entries.first
    checks.require(stored?.covered == [SourceRange(start: 1, end: 2)] && stored?.words.map(\.text) == ["fresh"],
                   "only the window just recognized and its words reach the index, never the cached ranges (\(String(describing: stored)))")

    // The file replaced after the window was taken: its words would be another file's. Nothing is stored.
    let later = await ProjectWordIndexing.Destination.capture(file)
    try Data(try Data(contentsOf: media.music).prefix(100_000)).write(to: file)
    later.harvested(window: SourceRange(start: 3, end: 4), words: [TimedWord(text: "stale", start: 3.2, end: 3.5)], of: cached)
    try await Task.sleep(nanoseconds: 1_500_000_000)
    let after = try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: Data(contentsOf: words)).entries.first
    checks.require(after?.covered == [SourceRange(start: 1, end: 2)], "a file replaced while its window was read gives no words")
}
