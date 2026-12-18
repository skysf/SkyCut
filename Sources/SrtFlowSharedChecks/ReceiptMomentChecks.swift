import Foundation
import SrtFlowShared

// The receipt's moments section (docs/plans/2026-12-18-code-shots.md section 9): moments that moved, appeared, went or are no longer
// shown, a split that changes nothing, shots drawn again (never "unchanged") and drawn with a simpler method, a part render narrowed to
// the frames it drew only when its base is the clip's movie from before, tied items explained when they moved with their moment, off
// their moment with each why (and never twice for the same offness), items and V1 cuts no longer on a moment, a tied line merged away;
// the counts and the rows' groups; a receipt without code shots byte for byte what it was; and its cost.

func runReceiptMomentChecks() {
    checkMomentChanges()
    checkSplitChangesNothing()
    checkDrawnAgain()
    checkPartRenders()
    checkFollowedAndOff()
    checkOffMomentReasons()
    checkNearMoments()
    checkWithoutCodeShots()
    checkMomentCounts()
    checkReviewCases()
    checkMomentCost()
}

// MARK: Fixtures: a 5 s glass shot on V2 at 1 s (page seconds = timeline − 1), an effect on A1, a title; 30 fps (half a frame 1/60 s)

private func shot(_ id: String = "S", page: String = "glass", movie: String? = "m1", start: Double = 1, end: Double = 6,
                  source: Double = 0, moments: [(String, Double)]? = [("crack", 0.5), ("land", 2)], method: SnapshotMethod? = nil,
                  composite: SnapshotComposite? = nil, digest: String? = nil, environment: String = "4|25A|621") -> SnapshotShot {
    let piece = MomentPiece(timelineStart: start, sourceStart: source, sourceDuration: end - start, speed: 1)
    return SnapshotShot(id: id, track: "V2", start: start, end: end, sourceStart: source, page: "motion:\(page)", movie: movie,
                        environment: environment,
                        moments: moments?.map { SnapshotMoment(name: $0.0, local: $0.1, at: MotionMomentTimes.time(of: $0.1, in: piece),
                                                               shown: MotionMomentTimes.shows($0.1, in: piece, epsilon: 0.0005)) },
                        method: method, composite: composite, movieDigest: digest)
}

/// The timeline: the shot's pieces on V2, an effect "fx" on A1 at `fx`, and whatever else is given.
private func timeline(_ shots: [SnapshotShot], fx: Double? = 3, ties: [SnapshotTie] = [], items: [SnapshotItem] = [],
                      subtitles: [SnapshotCue] = [], v1: [SnapshotPiece] = [], voices: [SnapshotVoice] = [],
                      linkage: Bool? = true) -> EditSnapshot {
    var tracks = [Fixture.picture(v1),
                  Fixture.picture(shots.map { Fixture.piece($0.id, $0.page, $0.start, $0.end, source: $0.sourceStart) }, lane: "v2", name: "V2")]
    if let fx { tracks.append(Fixture.sound([Fixture.piece("fx", "boom", fx, fx + 0.5, source: 0, audioOnly: true)], lane: "a1", name: "A1")) }
    var snapshot = Fixture.snapshot(tracks, items: items, subtitles: subtitles)
    snapshot.shots = shots
    snapshot.ties = ties
    snapshot.voices = voices
    snapshot.linkage = linkage
    return snapshot
}

private func tie(_ item: String = "fx", kind: String = "clip", shot: String = "S", moment: String = "land", offset: Double = 0,
                 anchor: Double?, start: Double, end: Double, voice: Bool = false, followers: [SnapshotFollower] = []) -> SnapshotTie {
    SnapshotTie(item: item, kind: kind, shot: shot, moment: moment, offset: offset, anchorAt: anchor, start: start, end: end, voice: voice,
                followers: followers)
}

private func receipt(_ before: EditSnapshot, _ after: EditSnapshot) -> EditReceipt {
    EditReceipt.make(diff: Fixture.diff(before, after), cuts: [], words: WordRevision(revision: "none", assets: [:]))
}

private func json(_ receipt: EditReceipt) -> [String: Any] {
    (try? receipt.json()).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
}

// MARK: The checks

private func checkMomentChanges() {
    // A re-render with another page moves "land" 3.0 → 2.5 and adds "spark"; "crack" goes.
    let before = timeline([shot()], fx: nil)
    let after = timeline([shot(page: "amber", movie: "m2", moments: [("land", 1.5), ("spark", 3)])], fx: nil)
    let moments = receipt(before, after).moments
    checkEqual(moments?.moved, [MovedMoment(shot: "S", moment: "land", from: 3, to: 2.5)], "a moment the re-render moved")
    checkEqual(moments?.appeared, [PlacedMoment(shot: "S", moment: "spark", at: 4)], "a moment it added")
    checkEqual(moments?.gone, [PlacedMoment(shot: "S", moment: "crack", at: 1.5)], "a moment no longer in the page")
    checkEqual(moments?.drawnAgain, [], "a new page is a render of something else, not the same shot drawn again")
    // Trimmed to 1…2.5 s: "land" (3 s) is no longer shown, at where it would be.
    let trimmed = timeline([shot(end: 2.5)], fx: nil)
    checkEqual(receipt(before, trimmed).moments?.notShown, [PlacedMoment(shot: "S", moment: "land", at: 3)], "a moment trimmed out")
    // Within half a frame is no move.
    let nudged = timeline([shot(moments: [("crack", 0.5), ("land", 2.01)])], fx: nil)
    check(receipt(before, nudged).moments == nil, "a moment within half a frame didn't move")
    // The shot deleted: its moments are gone.
    checkEqual(receipt(before, timeline([], fx: nil)).moments?.gone.map(\.moment), ["crack", "land"], "a deleted shot's moments are gone")
    // A movie from before moments (unknown) rendered with moments: they appear; one still unknown says nothing.
    let unknown = timeline([shot(moments: nil)], fx: nil)
    checkEqual(receipt(unknown, before).moments?.appeared.map(\.moment), ["crack", "land"], "moments a movie didn't know before appear")
    check(receipt(before, unknown).moments == nil, "a movie whose moments are unknown claims none gone")
}

private func checkSplitChangesNothing() {
    // Split at 2 s: the right piece (a new clip, its page's 0 s at the same second) shows "land"; the tie names it now.
    let before = timeline([shot()], ties: [tie(anchor: 3, start: 3, end: 3.5)])
    let after = timeline([shot(end: 2), shot("S2", start: 2, end: 6, source: 1)], ties: [tie(shot: "S2", anchor: 3, start: 3, end: 3.5)])
    let made = receipt(before, after)
    check(made.moments == nil, "a split changes no moment, and the tied effect still sits on it: \(String(describing: made.moments))")
    check(json(made)["moments"] == nil, "the JSON has no moments section then")
}

private func checkDrawnAgain() {
    // The same page drawn again with a simpler method (another key): a change, never unchanged; the simpler drawing needs a look.
    let best = SnapshotMethod(used: "webgpu", wanted: "webgpu"), simpler = SnapshotMethod(used: "webgl2", wanted: "webgpu", why: "lost")
    let before = timeline([shot(method: best)], fx: nil)
    let after = timeline([shot(movie: "m2", method: simpler)], fx: nil)
    let made = receipt(before, after)
    checkEqual(made.moments?.drawnAgain.map(\.why), [.anotherMethod], "drawn again with another method")
    checkEqual(made.moments?.steppedDown.map(\.used), ["webgl2"], "and with a simpler one: it needs a look")
    checkEqual(made.unchanged.runs, 0, "a shot drawn again is never counted unchanged")
    check(!made.unchanged.tracks.contains("V2 picture"), "nor its track")
    check(made.spots.contains { $0.kinds.contains(.drawnAgain(track: "V2")) && $0.kinds.contains(.steppedDown(track: "V2")) },
          "its spot names both: \(made.spots.map(\.kinds))")
    // Another rendering environment, the method the same.
    let elsewhere = timeline([shot(movie: "m3", method: best, environment: "4|26A|622")], fx: nil)
    checkEqual(receipt(before, elsewhere).moments?.drawnAgain.map(\.why), [.anotherSystem], "drawn again on another system")
    // The same movie: nothing; a simpler drawing from before the round is no news.
    check(receipt(after, after).moments == nil, "nothing drawn this round, nothing said (a simpler drawing from before included)")
}

private func checkPartRenders() {
    // Frames 3…5 s of the page drawn again over the movie the clip had (its digest "d1"): only 4…6 s of the timeline changed.
    let before = timeline([shot(digest: "d1")], fx: nil)
    let composite = SnapshotComposite(base: "d1", redrawn: [SourceSpan(start: 3, end: 5.875)])
    let after = timeline([shot(page: "glass2", movie: "m4", composite: composite)], fx: nil)
    let made = receipt(before, after)
    checkEqual(made.moments?.partRenders, [PartRender(shot: "S", track: "V2", redrawn: [SourceSpan(start: 4, end: 6)],
                                                      kept: [SourceSpan(start: 1, end: 4)])], "the part render, narrowed")
    checkEqual(made.changes.first { $0.clip == "S" }?.redrawn, [SourceSpan(start: 4, end: 6)], "its change says which seconds were drawn")
    let edited = made.spots.filter { $0.kinds.contains(.edited(track: "V2", sound: false)) }
    checkEqual(edited.map(\.from), [3], "its spot is the frames it drew (and a second before), not the whole shot")
    // Another base (the clip's movie was another one): the whole shot changed.
    let other = receipt(timeline([shot(digest: "d0")], fx: nil), after)
    check(other.moments?.partRenders.isEmpty ?? true, "a recipe on another movie is not narrowed")
    checkEqual(other.changes.first { $0.clip == "S" }?.redrawn, nil, "and its change is the whole shot")
    checkEqual(other.spots.filter { $0.kinds.contains(.edited(track: "V2", sound: false)) }.map(\.from), [0], "spotted whole")
    // Moved at the same time: not narrowed either.
    let moved = receipt(before, timeline([shot(page: "glass2", movie: "m4", start: 2, end: 7, composite: composite)], fx: nil))
    check(moved.moments?.partRenders.isEmpty ?? true, "a part render of a shot that also moved is not narrowed")
}

private func checkFollowedAndOff() {
    // The re-render moves "land" 3.0 → 2.5; the tied effect followed it (rule 14): explained, no move, counted unchanged.
    let before = timeline([shot()], ties: [tie(anchor: 3, start: 3, end: 3.5)])
    let followed = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], fx: 2.5,
                            ties: [tie(anchor: 2.5, start: 2.5, end: 3)])
    let made = receipt(before, followed)
    checkEqual(made.moments?.followed, [FollowedItem(item: "fx", kind: "clip", moment: "land", shift: -0.5)], "it moved with its moment")
    check(made.moves.isEmpty, "a tied item that moved with its moment is no unexplained move: \(made.moves)")
    checkEqual(made.unchanged.moved, 1, "it is counted unchanged, moved")
    check(made.moments?.offMoment.isEmpty ?? true, "and it is on its moment")
    // A tied title and its translation move with it: no item retimed.
    let title = SnapshotItem(kind: .text, id: "T", start: 3, end: 4, settings: "t")
    let line = SnapshotCue(id: "L", start: 3, end: 4, text: "crash", track: .translation)
    let tiedTitle = [tie("T", kind: "text", anchor: 3, start: 3, end: 4, followers: [SnapshotFollower(id: "L", kind: "translation")])]
    var movedTitle = title, movedLine = line
    (movedTitle.start, movedTitle.end, movedLine.start, movedLine.end) = (2.5, 3.5, 2.5, 3.5)
    let retimed = receipt(timeline([shot()], fx: nil, ties: tiedTitle, items: [title], subtitles: [line]),
                          timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], fx: nil,
                                   ties: [tie("T", kind: "text", anchor: 2.5, start: 2.5, end: 3.5,
                                              followers: [SnapshotFollower(id: "L", kind: "translation")])],
                                   items: [movedTitle], subtitles: [movedLine]))
    check(retimed.items.isEmpty, "a tied title and its translation that moved with the moment are no retimed items: \(retimed.items)")
    // The effect left where it was (Linkage off): off its moment by 0.5 s, why linkage_off; the same offness next round is not said again.
    let left = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])],
                        ties: [tie(anchor: 3, start: 3, end: 3.5)], linkage: false)
    let off = receipt(before, left)
    checkEqual(off.moments?.offMoment, [OffMomentItem(item: "fx", kind: "clip", shot: "S", moment: "land", offBy: 0.5, at: 3,
                                                      why: "linkage_off")], "a tied item left off its moment, and why")
    check(off.spots.contains { $0.kinds.contains(.offMoment("land", why: .linkageOff)) }, "its spot says so")
    check(receipt(left, left).moments == nil, "off by as much before the round: nothing new")
}

private func checkOffMomentReasons() {
    let moved = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 0.1)])], fx: 2.6,
                         ties: [tie(anchor: 3, start: 2.6, end: 3.1)])
    // Its anchor is 0.4 s into it: on "land" at 1.1 s it would start at 0.7 s… so move "land" to 0.1 s of a shot at 0 s instead.
    let early = timeline([shot(page: "amber", movie: "m2", start: 0, end: 5, moments: [("crack", 0.5), ("land", 0.1)])], fx: 2.6,
                         ties: [tie(anchor: 3, start: 2.6, end: 3.1)])
    let before = timeline([shot()], fx: 2.6, ties: [tie(anchor: 3, start: 2.6, end: 3.1)])
    checkEqual(receipt(before, early).moments?.offMoment.first?.why, "before_start", "following would start it before 0:00")
    checkEqual(receipt(before, moved).moments?.offMoment.first?.why, nil, "Linkage on and nothing to tell: no why")
    // A tied narration whose moment moved onto other speech.
    let narration = [tie(anchor: 3, start: 3, end: 3.5, voice: true)]
    let speech = [SnapshotVoice(id: "other", start: 2.2, end: 2.8), SnapshotVoice(id: "fx", start: 3, end: 3.5)]
    let blocked = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], ties: narration, voices: speech)
    checkEqual(receipt(timeline([shot()], ties: narration), blocked).moments?.offMoment.first?.why, "voice_over_voice",
               "following would put its voice over other speech")
    // Drawn again in another rendering environment with other moments (a recovery moves no item).
    let recovered = timeline([shot(movie: "m5", moments: [("crack", 0.5), ("land", 1.5)], environment: "4|26A|622")],
                             ties: [tie(anchor: 3, start: 3, end: 3.5)])
    checkEqual(receipt(timeline([shot()], ties: [tie(anchor: 3, start: 3, end: 3.5)]), recovered).moments?.offMoment.first?.why,
               "other_system", "its shot was drawn again elsewhere with this moment moved")
    // add_clips follow whose moment moved near 0:00 meanwhile: it landed at 0, its hit second off the moment: reported, never "on".
    let landed = timeline([shot(start: 0, end: 5, moments: [("land", 0.1)])], fx: 0, ties: [tie(anchor: 0.4, start: 0, end: 0.5)])
    let clamped = receipt(timeline([shot(start: 0, end: 5, moments: [("land", 0.1)])], fx: nil), landed)
    checkEqual(clamped.moments?.offMoment.first?.why, "before_start", "a follow that couldn't land before 0:00 is off its moment")
}

private func checkNearMoments() {
    // A title starting on "land" (3 s) and a V1 cut there; the re-render moves "land" to 2.5 s; neither is tied.
    let title = SnapshotItem(kind: .text, id: "T", start: 3, end: 4, settings: "t")
    let v1 = [Fixture.piece("a", "A", 0, 3, source: 0), Fixture.piece("b", "B", 3, 8, source: 0)]
    let before = timeline([shot()], fx: nil, items: [title], v1: v1)
    let after = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], fx: nil, items: [title], v1: v1)
    let near = receipt(before, after).moments?.nearMoment ?? []
    checkEqual(Set(near.map(\.kind)), ["text", "cut"], "the title and the V1 cut that sat on the moment: \(near)")
    checkEqual(near.first { $0.kind == "cut" }?.item, "a|b", "the cut is named by its two clips")
    // Both moved by the moment's shift (a V1 ripple carried the shot): still on it.
    var carried = title
    (carried.start, carried.end) = (2.5, 3.5)
    let together = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], fx: nil, items: [carried])
    check(receipt(timeline([shot()], fx: nil, items: [title]), together).moments?.nearMoment.isEmpty ?? true, "moved with it: still on it")
    // Two tied lines merged: the one merged away took its tie with it, and that shows.
    let one = SnapshotCue(id: "L1", start: 1.5, end: 2.8, text: "it cracks"), two = SnapshotCue(id: "L2", start: 3, end: 4, text: "it lands")
    var merged = one
    (merged.end, merged.text) = (4, "it cracks it lands")
    let ties = [tie("L1", kind: "subtitle", moment: "crack", anchor: 1.5, start: 1.5, end: 2.8),
                tie("L2", kind: "subtitle", anchor: 3, start: 3, end: 4)]
    let gone = receipt(timeline([shot()], fx: nil, ties: ties, subtitles: [one, two]),
                       timeline([shot()], fx: nil, ties: [tie("L1", kind: "subtitle", moment: "crack", anchor: 1.5, start: 1.5, end: 4)],
                                subtitles: [merged]))
    checkEqual(gone.moments?.nearMoment.map { "\($0.item) \($0.moment) \($0.gone == true)" }, ["L2 land true"],
               "a tied line merged away is no longer on its moment, said so")
    // A tied line's translation sat on the moment too: left off it with its line (Linkage off), it is its line's, not a near moment.
    let lineTie = [tie("Lo", kind: "subtitle", anchor: 3, start: 3, end: 4, followers: [SnapshotFollower(id: "Lt", kind: "translation")])]
    let lines = [SnapshotCue(id: "Lo", start: 3, end: 4, text: "lands"), SnapshotCue(id: "Lt", start: 3, end: 4, text: "aterriza", track: .translation)]
    let stayed = receipt(timeline([shot()], fx: nil, ties: lineTie, subtitles: lines),
                         timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])], fx: nil, ties: lineTie,
                                  subtitles: lines, linkage: false))
    checkEqual(stayed.moments?.offMoment.map(\.item), ["Lo"], "the tied line is off its moment")
    check(stayed.moments?.nearMoment.isEmpty ?? true, "its translation is its line's, not a near moment of its own")
}

private func checkWithoutCodeShots() {
    // Two timelines without code shots or ties: no moments section, the JSON's keys as they always were.
    let plain = Fixture.snapshot([Fixture.sound([Fixture.piece("a", "T", 0, 3, source: 0)])])
    var edited = plain
    edited.tracks[0].pieces[0].settings = "louder"
    let made = receipt(plain, edited)
    check(made.moments == nil && json(made)["moments"] == nil, "no code shots, no moments section")
    check(!made.summary.contains("moment"), "and the summary line says nothing of moments")
    // A project with a code shot that the round didn't touch: the same.
    let still = receipt(timeline([shot()]), timeline([shot()]))
    check(still.moments == nil && json(still)["moments"] == nil && still.summary.hasPrefix("No changes."),
          "a code shot the round didn't touch adds nothing: \(still.summary)")
}

/// Each kind's group is where the counts count it (RowChecks' rule, for a code shot's kinds).
private func checkMomentCounts() {
    let simpler = SnapshotMethod(used: "2d", wanted: "webgpu", why: "no adapter")
    let title = SnapshotItem(kind: .text, id: "T", start: 3, end: 4, settings: "t")
    let before = timeline([shot()], ties: [tie(anchor: 3, start: 3, end: 3.5)], items: [title])
    let after = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)], method: simpler)],
                         ties: [tie(anchor: 3, start: 3, end: 3.5)], items: [title], linkage: false)
    let made = receipt(before, after)
    let moments = made.moments
    checkEqual(moments?.offMoment.count, 1, "one tied item off its moment")
    checkEqual(moments?.nearMoment.count, 1, "one untied title no longer on it")
    checkEqual(moments?.steppedDown.count, 1, "one simpler drawing")
    checkEqual(made.counts.needsLook, 3, "each of them needs a look")
    checkEqual(made.counts.changed, made.changes.count + (moments?.changedCount ?? 0), "changed counts the run and the moments that changed")
    let rows = made.allSpots.flatMap(\.kinds)
    for kind in rows where kind.group == .needsLook {
        switch kind {
        case .offMoment, .nearMoment, .steppedDown: continue
        default: check(false, "only the code shot's findings need a look here: \(kind)")
        }
    }
    check(rows.contains(.moment("land", .moved)) && rows.contains(.moment("crack", .moved)) == false, "the moved moment has its row")
    check(made.summary.contains("tied item(s) off their moment") && made.summary.contains("item(s) no longer on a moment"),
          "the summary line says them: \(made.summary)")
}

/// The fresh review's cases (2026-12-19): a part render beside another change to its shot, a shot carried whole, a tie moved to
/// another shot's moment of the same name, a tied item nudged while its moment stayed.
private func checkReviewCases() {
    // Frames 3…5 s drawn again over the clip's own movie, and the shot dimmed in the same round: the whole shot changed.
    let composite = SnapshotComposite(base: "d1", redrawn: [SourceSpan(start: 3, end: 5.875)])
    var dimmed = timeline([shot(page: "glass2", movie: "m4", composite: composite)], fx: nil)
    dimmed.tracks[1].pieces[0].settings = "opacity 0.5"
    let both = receipt(timeline([shot(digest: "d1")], fx: nil), dimmed)
    check(both.moments?.partRenders.isEmpty ?? true, "a part render beside another change to its shot is not narrowed")
    checkEqual(both.changes.first { $0.clip == "S" }?.redrawn, nil, "and its change is the whole shot")
    // The shot carried whole by 2 s (a ripple before it): no moment of its own moved; the effect left on "land" is no longer on it.
    let carried = receipt(timeline([shot()]), timeline([shot(start: 3, end: 8)]))
    check(carried.moments?.moved.isEmpty ?? true, "a shot carried whole moves no moment: \(String(describing: carried.moments?.moved))")
    checkEqual(carried.moments?.nearMoment.map(\.item), ["fx"], "what sat on its moment and stayed is no longer on it")
    // Played at twice the speed: its moments moved within it.
    var fast = shot(end: 3.5)
    fast.speed = 2
    fast.moments = fast.moments?.map { var moment = $0; moment.at = 1 + moment.local / 2; return moment }
    checkEqual(receipt(timeline([shot()], fx: nil), timeline([fast], fx: nil)).moments?.moved.map(\.moment), ["crack", "land"],
               "a speed change moves its moments within the shot")
    // An effect tied to S1's "land" (3 s) re-tied to S2's "land" (12 s): a move of its own, not one with its moment.
    let other = shot("S2", page: "other", movie: "m9", start: 10, end: 15, moments: [("land", 2)])
    let retied = receipt(timeline([shot(), other], ties: [tie(anchor: 3, start: 3, end: 3.5)]),
                         timeline([shot(), other], fx: 12, ties: [tie(shot: "S2", anchor: 12, start: 12, end: 12.5)]))
    check(retied.moments?.followed.isEmpty ?? true, "a tie moved to another shot's moment of that name is no follower")
    check(retied.moves.contains { $0.track == "A1" }, "its move is reported as one: \(retied.moves)")
    // Nudged by a hundredth of a second (inside half a frame) while its moment stayed: no follower either.
    let nudged = receipt(timeline([shot()], ties: [tie(anchor: 3, start: 3, end: 3.5)]),
                         timeline([shot()], fx: 3.01, ties: [tie(anchor: 3.01, start: 3.01, end: 3.51)]))
    check(nudged.moments?.followed.isEmpty ?? true, "a tied item nudged while its moment stayed is no follower")
}

/// Receipts with each of a code shot's kinds, for RowChecks' rule that a row's group is where the counts count it.
func momentReceiptsForRows() -> [(String, EditReceipt)] {
    let title = SnapshotItem(kind: .text, id: "T", start: 3, end: 4, settings: "t")
    let before = timeline([shot(method: SnapshotMethod(used: "webgpu", wanted: "webgpu"))], ties: [tie(anchor: 3, start: 3, end: 3.5)],
                          items: [title])
    let rerendered = timeline([shot(page: "amber", movie: "m2", moments: [("crack", 0.5), ("land", 1.5)])],
                              ties: [tie(anchor: 3, start: 3, end: 3.5)], items: [title], linkage: false)
    let simpler = timeline([shot(movie: "m3", method: SnapshotMethod(used: "2d", wanted: "webgpu"))],
                           ties: [tie(anchor: 3, start: 3, end: 3.5)], items: [title])
    let deleted = timeline([], ties: [], items: [title])
    return [("a tied item off its moment and a title no longer on it", receipt(before, rerendered)),
            ("a shot drawn again with a simpler method", receipt(before, simpler)), ("a shot deleted with its moments", receipt(before, deleted))]
}

/// 200 shots of 24 moments, 500 tied items and 2,000 untied ones: the section well inside the receipt's budget.
private func checkMomentCost() {
    func side(_ shift: Double) -> EditSnapshot {
        let shots = (0..<200).map { index -> SnapshotShot in
            let moments: [(String, Double)] = (0..<24).map { ("m\($0)", Double($0) * 0.3 + shift) }
            let start = Double(index) * 10
            return shot("S\(index)", start: start, end: start + 8, moments: moments)
        }
        let ties = (0..<500).map { index -> SnapshotTie in
            let at: Double = Double(index % 200) * 10 + Double(index % 24) * 0.3 + shift
            return tie("t\(index)", shot: "S\(index % 200)", moment: "m\(index % 24)", anchor: at, start: at, end: at + 0.2)
        }
        let items = (0..<2_000).map { SnapshotItem(kind: .text, id: "i\($0)", start: Double($0), end: Double($0) + 1, settings: "x") }
        return timeline(shots, fx: nil, ties: ties, items: items)
    }
    let started = Date()
    let made = receipt(side(0), side(0.1))
    let seconds = Date().timeIntervalSince(started)
    checkEqual(made.moments?.followed.count, 500, "every tied item followed its moment")
    print("Moments section: \(String(format: "%.3f", seconds)) s (200 shots × 24 moments, 500 ties, 2,000 items)")
    check(seconds < 0.5, "the moments section takes \(String(format: "%.3f", seconds)) s; the budget is 0.5 s")
}
