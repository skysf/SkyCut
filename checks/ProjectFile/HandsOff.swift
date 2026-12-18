import Foundation

// The hands-off ranges (ProjectHandsOff, format 42, 2026-12-18; docs/architecture/video-edit-project-file.md v42): the media the
// person changed by hand, which no automatic fix of the edit receipt may touch. The v42 gate, the key written only with ranges,
// a round trip, an older file without the key (none), a newer file refused, and a damaged key or range that holds back every
// fix instead of stopping the project from opening (and is written back as it is).

func checkHandsOff(root: URL) throws {
    let dir = root.appendingPathComponent("hands-off")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let media = dir.appendingPathComponent("take.mov")
    try Data("t".utf8).write(to: media)
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: media, sourceDuration: 9, timelineStart: 0)]
    let ranges = ProjectHandsOff(ranges: [
        .init(asset: "sha256:abc", file: media.path, start: 3, end: 5.25),
        .init(asset: "path:/elsewhere/b.mov", file: "/elsewhere/b.mov", start: 0, end: 1)
    ])
    check(ranges.requiresFormatVersion42 && !ProjectHandsOff().requiresFormatVersion42, "ranges need v42; none don't")
    checkEqual(VideoEditProjectFile.latestFormatVersion, 42, "the reader knows v42")

    let file = dir.appendingPathComponent("hands-off.skycut")
    try VideoEditProjectIO.save(state, to: file, handsOff: ranges)
    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    checkEqual(raw?["formatVersion"] as? Int, 42, "a project is written as v42")
    check(raw?["handsOff"] != nil, "the ranges are written beside the timeline")
    check((raw?["timeline"] as? [String: Any])?["handsOff"] == nil, "and not inside it: undo never takes them back")
    checkEqual(try VideoEditProjectIO.load(from: file).handsOff, ranges, "the ranges survive a round trip")

    let plain = dir.appendingPathComponent("plain.skycut")
    try VideoEditProjectIO.save(state, to: plain)
    let plainText = try String(contentsOf: plain, encoding: .utf8)
    check(!plainText.contains("handsOff"), "no ranges, no key")

    // An older file (v41, no key): none. A newer one is refused, as every newer file is.
    let older = dir.appendingPathComponent("older.skycut")
    try plainText.replacingOccurrences(of: #""formatVersion" : 42"#, with: #""formatVersion" : 41"#)
        .write(to: older, atomically: true, encoding: .utf8)
    check(try VideoEditProjectIO.load(from: older).handsOff.isEmpty, "an older file reads as no ranges")
    let newer = dir.appendingPathComponent("newer.skycut")
    try plainText.replacingOccurrences(of: #""formatVersion" : 42"#, with: #""formatVersion" : 43"#)
        .write(to: newer, atomically: true, encoding: .utf8)
    check((try? VideoEditProjectIO.load(from: newer)) == nil, "a newer file is refused")

    // A damaged key or range: the project still opens, and nothing can be fixed until someone looks (safe side).
    let text = try String(contentsOf: file, encoding: .utf8)
    guard let keyRange = text.range(of: #""handsOff" : {"#) else { return check(false, "the written key was not found") }
    let damagedKey = dir.appendingPathComponent("damaged-key.skycut")
    try (String(text[..<keyRange.lowerBound]) + #""handsOff" : "nonsense", "unused" : {"#
        + String(text[keyRange.upperBound...])).write(to: damagedKey, atomically: true, encoding: .utf8)
    let keyLoaded = try VideoEditProjectIO.load(from: damagedKey)
    checkEqual(keyLoaded.handsOff, ProjectHandsOff(ranges: [ProjectHandsOff.everything]),
               "an unreadable key opens as a range that holds back every fix")
    // A key without its ranges is damaged too, never no protection (Codex CXRCPT5).
    let emptyKey = dir.appendingPathComponent("empty-key.skycut")
    try (String(text[..<keyRange.lowerBound]) + #""handsOff" : {}, "unused" : {"#
        + String(text[keyRange.upperBound...])).write(to: emptyKey, atomically: true, encoding: .utf8)
    checkEqual(try VideoEditProjectIO.load(from: emptyKey).handsOff, ProjectHandsOff(ranges: [ProjectHandsOff.everything]),
               "a key with no ranges (handsOff: {}) opens as a range that holds back every fix")
    let damagedRange = dir.appendingPathComponent("damaged-range.skycut")
    try text.replacingOccurrences(of: #""end" : 5.25"#, with: #""end" : 2"#).write(to: damagedRange, atomically: true, encoding: .utf8)
    let rangeLoaded = try VideoEditProjectIO.load(from: damagedRange).handsOff
    check(rangeLoaded.ranges.contains(ProjectHandsOff.everything) && rangeLoaded.ranges.count == 2,
          "a range ending before it starts holds back every fix; the others stay: \(rangeLoaded)")
    let resaved = dir.appendingPathComponent("resaved.skycut")
    try VideoEditProjectIO.save(state, to: resaved, handsOff: rangeLoaded)
    checkEqual(try VideoEditProjectIO.load(from: resaved).handsOff, rangeLoaded, "and is written back as it is")
}
