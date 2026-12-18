import Foundation
import SrtFlowCore

// The movie format somebody asked for on a web-motion clip (WebMotionClipRecord.forcedFormat, 2026-12-13;
// docs/architecture/video-edit-project-file.md v41): the v41 gate, the key written only then, a round trip, an old project without the key and
// a format this build doesn't know (both: SkyCut decides), both halves of a split carrying it.

func checkMotionFormat(root: URL) throws {
    let dir = root.appendingPathComponent("motion-format")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let movie = dir.appendingPathComponent("motion.mov")
    try Data("m".utf8).write(to: movie)
    func clip(_ format: WebMotionClipRecord.ForcedFormat?, at start: Double) -> EditClip {
        var clip = EditClip(sourceURL: movie, sourceDuration: 4, timelineStart: start)
        clip.webMotion = WebMotionClipRecord(page: "<p>", duration: 4, fps: 24, forcedFormat: format)
        return clip
    }
    let free = clip(nil, at: 0), forced = clip(.prores4444, at: 5)
    var state = TimelineState()
    state.overlayTracks = [EditLane(clips: [free])]
    check(!state.requiresFormatVersion41, "a motion clip whose format SkyCut decides needs no v41")
    state.overlayTracks = [EditLane(clips: [free, forced])]
    check(state.requiresFormatVersion41, "a forced movie format needs v41")

    let file = dir.appendingPathComponent("motion-format.skycut")
    try VideoEditProjectIO.save(state, to: file)
    let text = try String(contentsOf: file, encoding: .utf8)
    checkEqual(text.components(separatedBy: "prores4444").count - 1, 1, "only the clip with a forced format writes it")
    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    checkEqual(raw?["formatVersion"] as? Int, 42, "projects are written as v42")
    let loaded = try VideoEditProjectIO.load(from: file).timeline
    checkEqual(loaded.clip(with: forced.id)?.webMotion?.forcedFormat, .prores4444, "the forced format survives a round trip")
    check(loaded.clip(with: free.id)?.webMotion != nil && loaded.clip(with: free.id)?.webMotion?.forcedFormat == nil,
          "a clip without the key is SkyCut's to decide")

    let unknown = dir.appendingPathComponent("unknown-format.skycut")
    try text.replacingOccurrences(of: "prores4444", with: "av2").write(to: unknown, atomically: true, encoding: .utf8)
    let reread = try VideoEditProjectIO.load(from: unknown).timeline
    check(reread.clip(with: forced.id)?.webMotion?.page == "<p>" && reread.clip(with: forced.id)?.webMotion?.forcedFormat == nil,
          "a format this build doesn't know reads as SkyCut's to decide, and the project still opens")

    var split = state
    split.split(clipID: forced.id, at: 7)
    checkEqual(split.overlayTracks[0].clips.map { $0.webMotion?.forcedFormat }, [nil, .prores4444, .prores4444], "both halves of a split keep it")
}
