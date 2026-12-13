import Foundation

// The mark a motion movie leaves when it was cleaned up on purpose (WebMotionProjectFiles.CleanMark, 2026-12-13;
// docs/architecture/web-motion-renderer.md, section 17): which place wins (a movie always over a mark, beside the project before the stored path),
// what a load asks to render again, what a save to another folder takes along, and that a movie rendered again is no change of the project.
// Synthetic bytes; the clean-up itself, recovery and real renders are in scripts/check-motion-placement.sh (cleanup).

func checkMotionMarks(root: URL) throws {
    let manager = FileManager.default, dir = root.appendingPathComponent("motion-marks"), beside = dir.appendingPathComponent("SkyCut/Motion")
    let stored = root.appendingPathComponent("motion-marks-stored")
    for folder in [beside, stored] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
    let name = "motion-\(String(repeating: "b", count: 64))", file = dir.appendingPathComponent("marks.skycut")
    let carried = beside.appendingPathComponent(name + ".mov"), kept = stored.appendingPathComponent(name + ".mov")
    var clip = EditClip(sourceURL: kept, sourceDuration: 2, timelineStart: 1)
    clip.webMotion = WebMotionClipRecord(page: "<p>", duration: 2, fps: 24, provenance: .init(
        fingerprint: String(repeating: "b", count: 64), renderer: 2, macOS: "26.7", macOSBuild: "a", webKit: "1", fonts: [], renderedAt: Date(timeIntervalSince1970: 1)))
    func cache() -> WebMotionProjectFiles.Cache? { WebMotionProjectFiles.cache(for: clip, projectURL: file, exists: WebMotionProjectFiles.onDrive) }
    let mark = WebMotionProjectFiles.CleanMark(cleanedAt: Date(timeIntervalSince1970: 1_800_000_000), bytes: 250_000_000, seconds: 7.5)

    checkEqual(cache(), .init(sourceURL: carried, missing: true), "without a movie or a mark it is missing and belongs beside the project")
    try mark.write(beside: kept)
    checkEqual(cache(), .init(sourceURL: kept, missing: true, cleaned: true), "a mark beside the stored path: cleaned, and it stays findable there")
    try mark.write(beside: carried)
    checkEqual(cache(), .init(sourceURL: carried, missing: true, cleaned: true), "a mark beside the project comes first")
    checkEqual(WebMotionProjectFiles.CleanMark.read(beside: carried), mark, "the mark keeps when, how big and how long")
    try Data("m".utf8).write(to: kept)
    checkEqual(cache(), .init(sourceURL: carried, missing: true, cleaned: true), "cleaned up beside the project is cleaned up, also while the movie still lies where a copy came from")
    var copied = TimelineState()
    copied.overlayTracks = [EditLane(clips: [clip])]
    try VideoEditProjectIO.save(copied, to: file)
    check(!manager.fileExists(atPath: carried.path), "…and no save carries it in again (a Save As, a clean-up, then an undo)")
    try Data("m".utf8).write(to: carried)
    checkEqual(cache(), .init(sourceURL: carried, missing: false), "a movie beside the project wins over its mark")
    try manager.removeItem(at: carried)
    try manager.removeItem(at: WebMotionClipRecord.cleanMark(beside: carried))
    checkEqual(cache(), .init(sourceURL: kept, missing: false), "without a mark beside the project the stored movie is shown, over its own mark")
    try manager.removeItem(at: kept)
    try mark.write(beside: carried)

    var state = TimelineState()
    state.overlayTracks = [EditLane(clips: [clip])]
    try VideoEditProjectIO.save(state, to: file)
    let loaded = try VideoEditProjectIO.load(from: file)
    check(loaded.motionsToRegenerate.isEmpty && loaded.missingMedia.isEmpty, "opening a cleaned project asks for no render and reports no missing media")
    checkEqual(loaded.timeline.clip(with: clip.id)?.sourceURL, carried, "…and its clip points where the mark is")

    // Another folder: the mark goes along; a movie that is there already needs none, and a mark there is left as it is.
    let other = root.appendingPathComponent("motion-marks-copy")
    try manager.createDirectory(at: other, withIntermediateDirectories: true)
    let copy = other.appendingPathComponent("copy.skycut"), there = other.appendingPathComponent("SkyCut/Motion/\(name).mov")
    try VideoEditProjectIO.save(loaded.timeline, to: copy)
    checkEqual(WebMotionProjectFiles.CleanMark.read(beside: there), mark, "a save to another folder takes the mark along")
    check(try VideoEditProjectIO.load(from: copy).motionsToRegenerate.isEmpty, "…so the copy waits too")
    var newer = mark
    newer.seconds = 1
    try newer.write(beside: there)
    try VideoEditProjectIO.save(loaded.timeline, to: copy)
    checkEqual(WebMotionProjectFiles.CleanMark.read(beside: there), newer, "a mark that is there is kept")
    try manager.removeItem(at: WebMotionClipRecord.cleanMark(beside: there))
    try Data("m".utf8).write(to: there)
    try VideoEditProjectIO.save(loaded.timeline, to: copy)
    check(WebMotionProjectFiles.CleanMark.read(beside: there) == nil, "where the movie is there no mark is put")
    try Data("not a mark".utf8).write(to: WebMotionClipRecord.cleanMark(beside: carried))
    check(WebMotionProjectFiles.CleanMark.read(beside: carried) == nil && cache()?.cleaned == true, "a mark that can't be read still says: on purpose")

    // Where the mark can't be put the save says so, like for a movie: the copy would render by itself.
    let blocked = root.appendingPathComponent("motion-marks-blocked")
    try manager.createDirectory(at: blocked, withIntermediateDirectories: true)
    try Data("not a directory".utf8).write(to: blocked.appendingPathComponent("SkyCut"))
    var waiting = loaded.timeline
    try mark.write(beside: carried)
    waiting.update(clip.id) { $0.sourceURL = carried }
    check((try? VideoEditProjectIO.save(waiting, to: blocked.appendingPathComponent("b.skycut"))) == nil, "a mark that can't be carried fails the save")

    // A project that shows a movie without its page leaves word beside it, when it is saved and when it is opened.
    let plainMovie = beside.appendingPathComponent("motion-\(String(repeating: "d", count: 64)).mov"), plain = root.appendingPathComponent("motion-marks-plain.skycut")
    try Data("m".utf8).write(to: plainMovie)
    var showing = TimelineState()
    showing.mainClips = [EditClip(sourceURL: plainMovie, sourceDuration: 1)]
    try VideoEditProjectIO.save(showing, to: plain)
    check(manager.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: plainMovie).path), "saving it leaves the mark")
    try manager.removeItem(at: WebMotionProjectFiles.plainMark(beside: plainMovie))
    _ = try VideoEditProjectIO.load(from: plain)
    check(manager.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: plainMovie).path), "…and so does opening one from before there were marks")
    check(!manager.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: carried).path), "a film's own motions leave none")

    // Rendered again: another name, place, size and system. For the saved versions the project is the same; another page is not.
    var again = state
    again.update(clip.id) { clip in
        clip.sourceURL = there
        clip.webMotion?.provenance?.fingerprint = String(repeating: "c", count: 64)
        clip.webMotion?.provenance?.renderer = 3
        clip.info = MediaInfo(duration: 2, displaySize: CGSize(width: 320, height: 180), frameRate: 24, videoCodec: "hevc", audioCodec: nil, hasAudio: false,
                              audioCanCopyToMP4: false, fileBytes: 60_000_000)
    }
    checkEqual(WebMotionProjectFiles.normalizingCacheLocations(in: again), WebMotionProjectFiles.normalizingCacheLocations(in: state), "a movie rendered again is no change of the project")
    again.update(clip.id) { $0.webMotion?.page = "<p>other" }
    check(WebMotionProjectFiles.normalizingCacheLocations(in: again) != WebMotionProjectFiles.normalizingCacheLocations(in: state), "…another page is")
}
