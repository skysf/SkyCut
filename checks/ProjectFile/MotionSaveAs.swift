import Foundation

// A Save As into a folder where something already has a motion movie's name or its receipt's (WebMotionProjectFiles.carry and
// preparingForSave; docs/architecture/web-motion-renderer.md, section 15; Codex CXSHOTS6 R2, R3): a file of another size is taken only with
// a receipt that names its size or, from before code shots, passed each of the six checks once; anything else refuses the save and stays;
// a receipt left without its movie goes aside for the carried pair; a folder under the receipt's name is never moved or removed.
// Synthetic bytes; real renders and receipts are in scripts/check-motion-placement.sh.

func checkMotionSaveAs(root: URL) throws {
    let manager = FileManager.default, dir = root.appendingPathComponent("motion-save-as"), stored = dir.appendingPathComponent("stored")
    try manager.createDirectory(at: stored, withIntermediateDirectories: true)
    let name = "motion-\(String(repeating: "c", count: 64))", movie = stored.appendingPathComponent(name + ".mov")
    try Data("the movie".utf8).write(to: movie)
    var clip = EditClip(sourceURL: movie, sourceDuration: 2, timelineStart: 1)
    clip.webMotion = WebMotionClipRecord(page: "<p>", duration: 2, fps: 24, provenance: .init(
        fingerprint: String(repeating: "c", count: 64), renderer: 2, macOS: "26.7", macOSBuild: "a", webKit: "1", fonts: [], renderedAt: Date(timeIntervalSince1970: 1)))
    var state = TimelineState()
    state.overlayTracks = [EditLane(clips: [clip])]
    func destination(_ folder: String) throws -> (file: URL, movie: URL, receipt: URL) {
        let file = dir.appendingPathComponent(folder).appendingPathComponent("copy.skycut")
        let there = WebMotionProjectFiles.directory(for: file).appendingPathComponent(name + ".mov")
        try manager.createDirectory(at: there.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (file, there, WebMotionClipRecord.receipt(beside: there))
    }
    let six = ["loads", "frame_entry", "same_twice", "no_blank_frames", "no_page_errors", "no_timeout"].map { ["name": $0, "passed": true] as [String: Any] }
    func receipt(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
    // Another size there: only a receipt that vouches for it makes it the clip's.
    for (label, body, taken) in [("{}", try receipt([:]), false), ("six entries of one check", try receipt(["accepted": true, "checks": Array(repeating: six[0], count: 6)]), false),
                                 ("not accepted", try receipt(["accepted": false, "checks": six]), false), ("from before code shots, passed", try receipt(["accepted": true, "checks": six]), true),
                                 ("naming its size", try receipt(["movieBytes": 5]), true), ("naming another size", try receipt(["movieBytes": 6]), false)] {
        let there = try destination("beside-\(label.filter(\.isLetter))")
        try Data("other".utf8).write(to: there.movie)
        try body.write(to: there.receipt)
        let saved = (try? VideoEditProjectIO.save(state, to: there.file)) != nil
        check(saved == taken && (try? Data(contentsOf: there.movie)) == Data("other".utf8) && manager.fileExists(atPath: there.file.path) == taken,
              "a Save As over another file under the movie's name, its receipt \(label): \(taken ? "taken" : "refused"), the file as it was")
    }
    // The movie's name is free but a folder has its receipt's: refused, the folder as it was.
    let blocked = try destination("folder")
    try manager.createDirectory(at: blocked.receipt, withIntermediateDirectories: true)
    try Data("kept".utf8).write(to: blocked.receipt.appendingPathComponent("kept.txt"))
    check((try? VideoEditProjectIO.save(state, to: blocked.file)) == nil && (try? Data(contentsOf: blocked.receipt.appendingPathComponent("kept.txt"))) == Data("kept".utf8),
          "a folder under a receipt's name refuses the save and is never moved or removed")
    // A receipt left without its movie: the carried pair takes the place, nothing of it stays aside.
    let left = try destination("left")
    try receipt(["accepted": true, "checks": six, "movieBytes": 5]).write(to: left.receipt)
    try VideoEditProjectIO.save(state, to: left.file)
    let names = try manager.contentsOfDirectory(atPath: left.movie.deletingLastPathComponent().path)
    check((try? Data(contentsOf: left.movie)) == Data("the movie".utf8) && !manager.fileExists(atPath: left.receipt.path) && !names.contains { $0.hasPrefix(".motion-") },
          "a receipt left without its movie gives way to the carried movie (which has none here), and nothing stays beside it: \(names)")
    // Another SkyCut puts its pair there between the two steps: the save fails, its pair stays, the receipt set aside stays under its name.
    let raced = try destination("raced"), theirs = try receipt(["accepted": true, "checks": six, "movieBytes": 6]), old = try receipt(["left": true])
    try old.write(to: raced.receipt)
    WebMotionProjectFiles.beforeMoveForChecks = { place in
        try Data("theirs".utf8).write(to: place)
        try theirs.write(to: raced.receipt)
    }
    defer { WebMotionProjectFiles.beforeMoveForChecks = nil }
    var message = ""
    do { try VideoEditProjectIO.save(state, to: raced.file) } catch { message = error.localizedDescription }
    let aside = try manager.contentsOfDirectory(atPath: raced.movie.deletingLastPathComponent().path).filter { $0.hasPrefix(".motion-receipt-before-") }
    check((try? Data(contentsOf: raced.movie)) == Data("theirs".utf8) && (try? Data(contentsOf: raced.receipt)) == theirs && aside.count == 1
            && message.contains(aside.first ?? "-") && (try? Data(contentsOf: raced.movie.deletingLastPathComponent().appendingPathComponent(aside.first ?? "-"))) == old,
          "a pair another SkyCut put there meanwhile stays, and the receipt set aside is kept and named: \(message) \(aside)")
}
