import Foundation
import SrtFlowShared

// Hands-off ranges (edit receipt plan section 8): what a person's edit touched, as asset plus the media's own seconds. A trim
// touches only what it took or gave and its new edge; a fade only its window; a split that changes nothing touches nothing; a
// clip slid on its own, a setting changed or a clip removed is touched whole; a ripple's explained shift touches nothing else.
// Merging and the test a fix must pass (ends that only touch meet; a range that can't be placed meets every asset).

func runHandsOffChecks() {
    checkTrimsAndSplits()
    checkWholeRuns()
    checkMergingAndMeeting()
}

private func touched(_ before: [SnapshotTrack], _ after: [SnapshotTrack]) -> [HandsOffRange] {
    EditHandsOff.ranges(Fixture.diff(Fixture.snapshot(before), Fixture.snapshot(after)))
}

private func spans(_ ranges: [HandsOffRange], _ asset: String) -> [SourceSpan] {
    ranges.filter { $0.asset == asset }.map(\.source)
}

private func checkTrimsAndSplits() {
    let take = Fixture.talkingHead([("c", "T", 0, 10, 0)])
    // The tail trimmed from 10 to 8 s of the take: only what it took, edge included.
    let trimmed = touched(take, Fixture.talkingHead([("c", "T", 0, 8, 0)]))
    checkEqual(spans(trimmed, "T"), [SourceSpan(start: 8, end: 10)], "a trimmed tail touches only the seconds it lost")
    // A split that changes nothing touches nothing.
    checkEqual(touched(take, Fixture.talkingHead([("c", "T", 0, 5, 0), ("d", "T", 5, 10, 5)])), [], "a no-op split touches nothing")
    // A fade put on the tail: its window and the edge.
    let faded = [Fixture.sound([Fixture.piece("c", "T", 0, 10, source: 0, tail: SnapshotEdge(fade: 0.5))])]
    let fade = touched([Fixture.sound([Fixture.piece("c", "T", 0, 10, source: 0)])], faded)
    checkEqual(fade.map(\.source), [SourceSpan(start: 9.5, end: 10)], "a fade touches its window at that end")
    // A ripple delete of 3–5 s: the trimmed clip from its new edge; the half after it is a new clip, touched whole (safe side).
    let rippled = touched(take, Fixture.talkingHead([("c", "T", 0, 3, 0), ("d", "T", 3, 8, 5)]))
    checkEqual(spans(rippled, "T"), [SourceSpan(start: 3, end: 10)], "a ripple delete touches from its new edge on")
}

private func checkWholeRuns() {
    // A sound slid 0.1 s on its own (nothing before it explains it): touched whole; the picture over it is not touched.
    let picture = Fixture.picture([Fixture.piece("p", "P", 0, 10, source: 0)])
    let slid = touched([picture, Fixture.sound([Fixture.piece("s", "S", 2, 6, source: 1, audioOnly: true)], lane: "a1", name: "A1")],
                       [picture, Fixture.sound([Fixture.piece("s", "S", 2.1, 6.1, source: 1, audioOnly: true)], lane: "a1", name: "A1")])
    checkEqual(spans(slid, "S"), [SourceSpan(start: 1, end: 5)], "a sound slid on its own is touched whole")
    check(spans(slid, "P").isEmpty, "the picture it moved against is not touched")
    // A clip's volume changed: touched whole.
    let louder = touched(Fixture.talkingHead([("c", "T", 0, 10, 0)]),
                         [Fixture.picture([Fixture.piece("c", "T", 0, 10, source: 0)]),
                          Fixture.sound([Fixture.piece("c", "T", 0, 10, source: 0, settings: "volume 0.5")])])
    checkEqual(spans(louder, "T"), [SourceSpan(start: 0, end: 10)], "a setting changed touches the whole run")
    // The first shot deleted with a ripple: the second moved earlier by exactly what was removed (explained): untouched.
    let deleted = touched(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "B", 5, 10, 10)]), Fixture.talkingHead([("b", "B", 0, 5, 10)]))
    checkEqual(spans(deleted, "A"), [SourceSpan(start: 0, end: 5)], "the deleted shot is touched")
    check(spans(deleted, "B").isEmpty, "the shot a ripple moved (explained) is not: \(spans(deleted, "B"))")
}

private func checkMergingAndMeeting() {
    let merged = EditHandsOff.merged([
        HandsOffRange(asset: "T", file: "/t", source: SourceSpan(start: 5, end: 6)),
        HandsOffRange(asset: "T", file: "/t", source: SourceSpan(start: 1, end: 2)),
        HandsOffRange(asset: "T", file: "/t", source: SourceSpan(start: 2, end: 3)),
        HandsOffRange(asset: "U", file: "/u", source: SourceSpan(start: 1, end: 9))
    ])
    checkEqual(merged.map(\.source), [SourceSpan(start: 1, end: 3), SourceSpan(start: 5, end: 6), SourceSpan(start: 1, end: 9)],
               "touching stretches of one asset join; other assets stay apart")
    let ranges = [HandsOffRange(asset: "T", file: "/t", source: SourceSpan(start: 3, end: 5))]
    check(EditHandsOff.meets(ranges, asset: "T", file: "/x", span: SourceSpan(start: 2.8, end: 3), epsilon: 0.0005) != nil,
          "a fix that only reaches the edge the person made meets it")
    check(EditHandsOff.meets(ranges, asset: "T", file: "/x", span: SourceSpan(start: 2, end: 2.9), epsilon: 0.0005) == nil,
          "a fix before it does not")
    check(EditHandsOff.meets(ranges, asset: "U", file: "/t", span: SourceSpan(start: 4, end: 4.1), epsilon: 0.0005) != nil,
          "the same file meets even when its identity differs (proven later)")
    check(EditHandsOff.meets(ranges, asset: "U", file: "/u", span: SourceSpan(start: 4, end: 4.1), epsilon: 0.0005) == nil,
          "another file over the same seconds does not")
    let unplaced = [HandsOffRange(asset: "", file: "/gone", source: SourceSpan(start: 3, end: 5))]
    check(EditHandsOff.meets(unplaced, asset: "U", file: "/u", span: SourceSpan(start: 4, end: 4.1), epsilon: 0.0005) != nil,
          "a range that can't be placed meets every asset over its seconds")
    // Copied or relinked footage (Codex CXRCPT5): a range kept by path whose file has no remembered hash, and a touch whose
    // identity isn't proven, may be the same media at another path: the doubt holds the fix.
    let byPath = [HandsOffRange(asset: "path:/a/take.mov", file: "/a/take.mov", source: SourceSpan(start: 3, end: 5))]
    check(EditHandsOff.meets(byPath, asset: "sha256:abc", file: "/b/take.mov", span: SourceSpan(start: 4, end: 4.1), epsilon: 0.0005) != nil,
          "a range kept by path meets the same seconds of footage at another path")
    check(EditHandsOff.meets(ranges, asset: "path:/b/copy.mov", file: "/b/copy.mov", span: SourceSpan(start: 4, end: 4.1),
                             epsilon: 0.0005) != nil, "a touch whose identity isn't proven meets a range over its seconds")
}
