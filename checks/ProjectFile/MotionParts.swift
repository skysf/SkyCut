import Foundation
import SrtFlowCore

// A code shot drawn in parts and its render facts (WebMotionClipRecord.parts / earlier, WebMotionClipProvenance.moments / method;
// docs/plans/2026-12-18-code-shots.md, sections 5.3, 7.5 and 8.3; format 43): the v43 gate for each of them and none for a shot
// drawn whole, the keys written only when there is something, a round trip, a file from before (no keys: drawn whole, moments
// unknown) and a newer file refused, a recipe that doesn't read kept as one that can't be joined (never read as "drawn whole"),
// both halves of a split keeping the recipe.

func checkMotionParts(root: URL) throws {
    let dir = root.appendingPathComponent("motion-parts")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let movie = dir.appendingPathComponent("motion.mov")
    try Data("m".utf8).write(to: movie)
    func clip(at start: Double, _ change: (inout WebMotionClipRecord) -> Void = { _ in }) -> EditClip {
        var clip = EditClip(sourceURL: movie, sourceDuration: 4, timelineStart: start)
        var record = WebMotionClipRecord(page: "<p>new</p>", duration: 4, fps: 24)
        record.provenance = WebMotionClipProvenance(fingerprint: String(repeating: "a", count: 64), renderer: 3, macOS: "26.7", webKit: "1",
                                                    renderedAt: Date(timeIntervalSince1970: 1_800_000_000))
        change(&record)
        clip.webMotion = record
        return clip
    }
    let whole = clip(at: 0)
    var state = TimelineState()
    state.overlayTracks = [EditLane(clips: [whole])]
    check(!state.requiresFormatVersion43, "a code shot drawn whole, with no moments or method recorded, needs no v43")

    let parts = WebMotionClipParts(frameCount: 96, encodes: [.init(source: 0, firstFrame: 48), .init(source: 1, firstFrame: 0)],
                                   parts: [.init(start: 0, end: 48, encode: 1, drawn: "d1"), .init(start: 48, end: 96, encode: 0, drawn: "d2")],
                                   base: String(repeating: "b", count: 64), format: "hevc", hasAlpha: false)
    let composite = clip(at: 5) {
        $0.parts = parts
        $0.earlier = [WebMotionEarlierPage(page: "<p>old</p>", parametersJSON: "{\"text\":\"OLD\"}", fonts: ["Avenir Next"])]
    }
    let moments = clip(at: 10) { $0.provenance?.moments = [WebMotionClipMoment(name: "land", frame: 36, time: 1.5)] }
    let method = clip(at: 15) { $0.provenance?.method = WebMotionClipMethod(used: "webgl2", wanted: "webgpu", why: "The graphics device was lost.") }
    for (label, item) in [("a recipe of parts", composite), ("recorded moments", moments), ("a recorded method", method)] {
        var one = TimelineState()
        one.overlayTracks = [EditLane(clips: [whole, item])]
        check(one.requiresFormatVersion43, "\(label) needs v43: an older writer would drop it")
    }
    state.overlayTracks = [EditLane(clips: [whole, composite, moments, method])]

    let file = dir.appendingPathComponent("parts.skycut")
    try VideoEditProjectIO.save(state, to: file)
    let text = try String(contentsOf: file, encoding: .utf8)
    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    checkEqual(raw?["formatVersion"] as? Int, 43, "projects are written as v43")
    checkEqual(text.components(separatedBy: "\"earlier\"").count - 1, 1, "only the composite writes its earlier pages")
    checkEqual(text.components(separatedBy: "\"parts\"").count - 1, 2, "only the composite writes its recipe (the key and its own parts)")
    let loaded = try VideoEditProjectIO.load(from: file).timeline
    checkEqual(loaded.clip(with: composite.id)?.webMotion, composite.webMotion, "the recipe and its earlier pages survive a round trip")
    checkEqual(loaded.clip(with: moments.id)?.webMotion?.provenance?.moments, [WebMotionClipMoment(name: "land", frame: 36, time: 1.5)],
               "the moments survive a round trip")
    checkEqual(loaded.clip(with: method.id)?.webMotion?.provenance?.method?.why, "The graphics device was lost.",
               "the method used, wanted and why survive a round trip")
    check(loaded.clip(with: whole.id)?.webMotion?.parts == nil && loaded.clip(with: whole.id)?.webMotion?.provenance?.moments == nil,
          "a shot drawn whole stays whole, and moments never recorded stay unknown (nil), not none")

    // A file from before (v42): no keys, so drawn whole and moments unknown. A newer one is refused, as every newer file is.
    let older = dir.appendingPathComponent("older.skycut")
    var plain = TimelineState()
    plain.overlayTracks = [EditLane(clips: [whole])]
    try VideoEditProjectIO.save(plain, to: older)
    let olderText = try String(contentsOf: older, encoding: .utf8).replacingOccurrences(of: #""formatVersion" : 43"#, with: #""formatVersion" : 42"#)
    try olderText.write(to: older, atomically: true, encoding: .utf8)
    let reread = try VideoEditProjectIO.load(from: older).timeline.clip(with: whole.id)?.webMotion
    check(reread?.parts == nil && reread?.earlier.isEmpty == true && reread?.provenance?.moments == nil && reread?.provenance?.method == nil,
          "an older file opens drawn whole, its moments unknown")
    let newer = dir.appendingPathComponent("newer.skycut")
    try text.replacingOccurrences(of: #""formatVersion" : 43"#, with: #""formatVersion" : 44"#).write(to: newer, atomically: true, encoding: .utf8)
    check((try? VideoEditProjectIO.load(from: newer)) == nil, "a newer file is refused")

    // A recipe that doesn't read is kept as one that can't be joined again: never read as "drawn whole".
    let damaged = dir.appendingPathComponent("damaged.skycut")
    try text.replacingOccurrences(of: "\"frameCount\"", with: "\"frameCounted\"").write(to: damaged, atomically: true, encoding: .utf8)
    let broken = try VideoEditProjectIO.load(from: damaged).timeline.clip(with: composite.id)?.webMotion
    check(broken?.parts == WebMotionClipParts.unreadable && broken?.page == "<p>new</p>",
          "a damaged recipe opens as one that can't be joined again, the project with it")

    var split = state
    split.split(clipID: composite.id, at: 7)
    checkEqual(split.overlayTracks[0].clips.filter { $0.webMotion?.parts == parts }.count, 2, "both halves of a split keep the recipe")
}
