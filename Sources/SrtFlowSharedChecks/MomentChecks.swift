import Foundation
import SrtFlowShared

// A code shot's moments (docs/plans/2026-12-18-code-shots.md, sections 5 and 7.8): the page contract's names and bounds,
// snapping on the render's grid (handed in, as the helper does), agreement between page instances and between attempts,
// the record's hit, the no-change warning, a composite's moments, and their timeline times through trims, speed and splits.

/// A render's grid at 24 fps, 48 frames (2 s), rounding as FrameGrid does: the helper hands its own in.
private let fps = 24.0
private func frameOf(_ t: Double) -> Int { Int((t * fps - 1e-6).rounded(.up)) }
private func timeOf(_ frame: Int) -> Double { Double(frame) / fps }

func runMomentChecks() {
    runMomentReadingChecks()
    runMomentCombiningChecks()
    runMomentTimeChecks()
}

private func read(_ json: String?) -> MotionMoments.Reading {
    MotionMoments.read(json: json, lastFrame: 47, lastTime: timeOf(47), frameOf: frameOf)
}

private func isMalformed(_ reading: MotionMoments.Reading, saying text: String) -> Bool {
    if case .malformed(let why) = reading { return why.contains(text) }
    return false
}

private func runMomentReadingChecks() {
    checkEqual(read(nil), .none, "a page without moments declares none")
    checkEqual(read("null"), .none, "moments set to null declare none")
    checkEqual(read(#"{"land":1.5,"shatter_2":0}"#), .declared(["land": 1.5, "shatter_2": 0]), "a valid declaration is read whole")
    check(isMalformed(read("[1,2]"), saying: "must be an object"), "an array is malformed")
    check(isMalformed(read(#""land""#), saying: "must be an object"), "a string is malformed")
    check(isMalformed(read(#"{"land":"1.5"}"#), saying: "must be a number"), "a second written as a string is malformed")
    check(isMalformed(read(#"{"land":true}"#), saying: "must be a number"), "true is not a number of seconds")
    check(isMalformed(read(#"{"land":null}"#), saying: "must be a number"), "NaN (null after JSON) is malformed")
    check(isMalformed(read(#"{"hit":1}"#), saying: "may not name 'hit'"), "a page moment named hit is refused")
    check(isMalformed(read(#"{"Land":1}"#), saying: "is not allowed"), "an upper-case name is refused")
    check(isMalformed(read(#"{"1land":1}"#), saying: "is not allowed"), "a name starting with a digit is refused")
    check(isMalformed(read(#"{"lánd":1}"#), saying: "is not allowed"), "a name with an accent is refused")
    let long = String(repeating: "a", count: 33)
    check(isMalformed(read("{\"\(long)\":1}"), saying: "is not allowed"), "a 33-character name is refused")
    checkEqual(read("{\"\(String(repeating: "a", count: 32))\":1}"), .declared([String(repeating: "a", count: 32): 1]),
               "a 32-character name is allowed")
    check(isMalformed(read(#"{"land":-0.01}"#), saying: "outside the render"), "a moment before 0 s is refused")
    if case .declared = read("{\"land\":\(47.0 / 24)}") {} else { check(false, "a moment on the last frame (47/24 s) is allowed") }
    checkEqual(read(#"{"one":1,"zero":0}"#), .declared(["one": 1, "zero": 0]), "the numbers 1 and 0 are seconds, not booleans")
    check(isMalformed(read(#"{"land":1.96}"#), saying: "outside the render"), "a moment after the last frame is refused")
    var asked = false
    let huge = MotionMoments.read(json: #"{"land":1e300}"#, lastFrame: 47, lastTime: timeOf(47)) { asked = true; return frameOf($0) }
    check(isMalformed(huge, saying: "outside the render") && !asked, "a huge second is refused before it is made a frame number")
    let many = (0..<25).map { "\"m\($0)\":0" }.joined(separator: ",")
    check(isMalformed(read("{\(many)}"), saying: "at most 24"), "25 moments are refused")
    let enough = (0..<24).map { "\"m\($0)\":0" }.joined(separator: ",")
    if case .declared(let all) = read("{\(enough)}") { checkEqual(all.count, 24, "24 moments are allowed") } else { check(false, "24 moments are allowed") }

    let snapped = MotionMoments.snap(["land": 1.5, "rise": 0.51, "start": 0], frameOf: frameOf, timeOf: timeOf)
    checkEqual(snapped, [MotionMoment(name: "start", frame: 0, time: 0), MotionMoment(name: "rise", frame: 13, time: 13.0 / 24),
                         MotionMoment(name: "land", frame: 36, time: 1.5)],
               "moments snap to the first frame at or after them, in frame order")
    checkEqual(MotionMoments.snap(["noise": 0.5 + 1e-12], frameOf: frameOf, timeOf: timeOf).first?.frame, 12,
               "float noise just past a frame boundary stays on that frame, as FrameGrid rounds")
}

private func runMomentCombiningChecks() {
    check(MotionMoments.disagreement(["land": 1.5], ["land": 1.5]) == nil, "two instances that declare the same agree")
    check(MotionMoments.disagreement(["land": 1.5], ["land": 1.25])?.contains("at 1.5 s on one page instance and at 1.25 s") == true,
          "a disagreement names both values")
    check(MotionMoments.disagreement(["land": 1.5], [:])?.contains("missing") == true, "a moment one instance lacks disagrees")
    let first = [MotionMoment(name: "land", frame: 36, time: 1.5)]
    check(MotionMoments.disagreement(first, first) == nil, "two attempts with the same frames agree")
    check(MotionMoments.disagreement(first, [MotionMoment(name: "land", frame: 37, time: 37.0 / 24)])?.contains("frame 36") == true,
          "a step-down that moves a moment is refused, naming both frames")

    checkEqual(MotionMoments.withHit(first, hit: 0.3, frame: 8).map(\.name), ["hit", "land"], "a hit above 0 counts as a moment")
    checkEqual(MotionMoments.withHit(first, hit: 0.3, frame: 8).first?.time, 0.3, "…at its raw second, as placement uses it")
    checkEqual(MotionMoments.withHit(first, hit: 0, frame: 0), first, "a hit of 0 is no moment")

    let hashes = ["a", "b", "b", "c"]
    let moments = [MotionMoment(name: "start", frame: 0, time: 0), MotionMoment(name: "same", frame: 2, time: 2.0 / 24),
                   MotionMoment(name: "changes", frame: 3, time: 3.0 / 24)]
    checkEqual(MotionMoments.unchanged(moments, frameHashes: hashes).map(\.name), ["same"],
               "only a moment whose frame looks like the one before is warned about (never frame 0)")

    let base = [MotionMoment(name: "rise", frame: 5, time: 5.0 / 24), MotionMoment(name: "land", frame: 36, time: 1.5)]
    let new = [MotionMoment(name: "glow", frame: 20, time: 20.0 / 24), MotionMoment(name: "land", frame: 40, time: 40.0 / 24)]
    let range = MotionMoments.composite([.init(frames: 0..<12, moments: base), .init(frames: 12..<24, moments: new),
                                         .init(frames: 24..<48, moments: base)])
    checkEqual(range, .moments([MotionMoment(name: "rise", frame: 5, time: 5.0 / 24), MotionMoment(name: "glow", frame: 20, time: 20.0 / 24),
                                MotionMoment(name: "land", frame: 36, time: 1.5)]),
               "a composite keeps the moments outside the range, takes the new page's inside it, drops the rest")
    let clash = MotionMoments.composite([.init(frames: 0..<38, moments: new), .init(frames: 38..<48, moments: base)])
    check(clash == .moments([MotionMoment(name: "glow", frame: 20, time: 20.0 / 24)]), "a name outside its own part is not taken")
    let twice = MotionMoments.composite([.init(frames: 0..<38, moments: base), .init(frames: 38..<48, moments: new)])
    if case .twice(let why) = twice { check(why.contains("'land'"), "one name in two parts is refused, by name") }
    else { check(false, "one name in two parts is refused") }
}

private func runMomentTimeChecks() {
    let whole = MomentPiece(timelineStart: 10, sourceStart: 0, sourceDuration: 2, speed: 1)
    checkClose(MotionMomentTimes.time(of: 1.5, in: whole), 11.5, "an untrimmed piece shows a moment at start + second")
    let trimmed = MomentPiece(timelineStart: 10, sourceStart: 0.5, sourceDuration: 1, speed: 2)
    checkClose(MotionMomentTimes.time(of: 1.5, in: trimmed), 10.5, "trim and speed: start + (second − sourceStart) / speed")
    check(!MotionMomentTimes.shows(1.5, in: trimmed, epsilon: 0.0005), "a moment at the trimmed piece's end isn't shown (half-open)")
    checkClose(MotionMomentTimes.time(of: 0.25, in: trimmed), 9.875, "a moment trimmed out still gets a time, computed the same way")
    // A split exactly at the moment, with float noise on either side of the cut: the right piece shows it, never both.
    for noise in [0, 1e-9, -1e-9] {
        let left = MomentPiece(timelineStart: 0, sourceStart: 0, sourceDuration: 1.25 + noise, speed: 1)
        let right = MomentPiece(timelineStart: 1.25 + noise, sourceStart: 1.25 + noise, sourceDuration: 0.75 - noise, speed: 1)
        check(!MotionMomentTimes.shows(1.25, in: left, epsilon: 0.0005) && MotionMomentTimes.shows(1.25, in: right, epsilon: 0.0005),
              "a split at the moment gives it to the right piece (noise \(noise))")
    }
    let placed = MotionMomentTimes.place([MotionMoment(name: "land", frame: 36, time: 1.5)], in: whole, epsilon: 0.0005)
    checkEqual(placed, [MotionMomentTimes.Placed(name: "land", local: 1.5, at: 11.5, shown: true)], "a placed moment has its time and shows")
}
