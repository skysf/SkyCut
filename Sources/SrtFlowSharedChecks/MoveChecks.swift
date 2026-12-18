import Foundation
import SrtFlowShared

// Moves and holes (plan sections 3, 4.2; Codex CXRCPT1 finding 6, the WhyWithSky acceptance 12.5): a run moved over an
// unchanged track is a change, never "No changes"; a shot moved with what sits on it is one move (its sounds follow V1);
// the spots mark the edges that moved, not the whole gap; a sentence deleted without a ripple leaves a hole that is named;
// a ripple delete moves what follows (explained) and leaves no hole; a narration moved on its own is a move of its own; an
// effect that stayed behind one that followed its shot is not listed moved (acceptance 13.5 item 4).

func runMoveChecks() {
    checkOverlayMoved()
    checkMoveBehindAnEdit()
    checkMoveBehindADissolve()
    checkShotMovedWithItsSounds()
    checkEffectThatStayed()
    checkHoles()
}

private func receipt(_ before: EditSnapshot, _ after: EditSnapshot) -> EditReceipt {
    let diff = Fixture.diff(before, after)
    let cuts = EditCuts.exposed(diff).map { cut -> EditCut in
        var judged = cut
        judged.outgoing?.verdict = CutVerdict(kind: .inPause)
        judged.incoming?.verdict = CutVerdict(kind: .inPause)
        return judged
    }
    return EditReceipt.make(diff: diff, cuts: cuts, words: .empty)
}

private func checkOverlayMoved() {
    // Codex's probe: a three-second overlay moved from 1 s to 4 s over an unchanged 30-second main track.
    let main = Fixture.picture([Fixture.piece("m", "M", 0, 30, source: 0)])
    let before = Fixture.snapshot([main, Fixture.picture([Fixture.piece("o", "O", 1, 4, source: 0)], lane: "v2", name: "V2")])
    let after = Fixture.snapshot([main, Fixture.picture([Fixture.piece("o", "O", 4, 7, source: 0)], lane: "v2", name: "V2")])
    let moved = receipt(before, after)
    check(!moved.isEmpty, "an overlay moved over an unchanged track is a change: \(moved.summary)")
    checkEqual(moved.moves.map(\.track), ["V2"], "the move is named on its track")
    checkClose(moved.moves.first?.shift, 3, "with how far it moved")
    checkEqual(moved.moves.first?.edges, [4], "its head is the edge that moved (nothing after it on V2)")
    check(moved.summary.contains("moved") && !moved.summary.hasPrefix("No changes"), "the summary says so: \(moved.summary)")
    checkEqual(moved.unchanged.runs, 1, "the moved run is not counted unchanged; the main track is")
}

/// Codex CXRCPT2 E: the first overlay's opacity changed and the second moved 4 s later. A settings change adds no time, so
/// it explains no move: the second overlay is reported. A trim without a ripple explains nothing moving either.
private func checkMoveBehindAnEdit() {
    let main = Fixture.picture([Fixture.piece("m", "M", 0, 30, source: 0)])
    func overlays(_ pieces: [SnapshotPiece]) -> EditSnapshot { Fixture.snapshot([main, Fixture.picture(pieces, lane: "v2", name: "V2")]) }
    let before = overlays([Fixture.piece("o1", "O", 1, 4, source: 0), Fixture.piece("o2", "P", 6, 9, source: 0)])
    let after = overlays([Fixture.piece("o1", "O", 1, 4, source: 0, settings: "opacity 0.5"), Fixture.piece("o2", "P", 10, 13, source: 0)])
    let moved = receipt(before, after)
    checkEqual(moved.moves.map(\.clip), ["o2"], "a move behind a settings change is still a move")
    checkClose(moved.moves.first?.shift, 4, "of 4 s")
    let trimmed = overlays([Fixture.piece("o1", "O", 1, 3, source: 0), Fixture.piece("o2", "P", 6, 9, source: 0)])
    check(receipt(before, trimmed).moves.isEmpty, "a trim the gap took moves nothing after it")
    let rippled = overlays([Fixture.piece("o1", "O", 1, 3, source: 0), Fixture.piece("o2", "P", 5, 8, source: 0)])
    check(receipt(before, rippled).moves.isEmpty, "a trim that rippled moves what follows by exactly the time it removed: explained")
}

/// Codex CXRCPT3 E: a 1 s dissolve between A and B overlaps them without adding time (the render copy lends each 0.5 s), so
/// it explains no move: C moved 1 s on its own is reported, and D, which stayed, is not reported moving +0.000 s. A dissolve
/// the magnet packed (B and what follows 1 s earlier) explains exactly the time its overlap took: nothing moved.
private func checkMoveBehindADissolve() {
    let dissolve = SnapshotEdge(transition: 1, kind: "crossFade")
    let before = Fixture.snapshot([Fixture.picture([
        Fixture.piece("a", "A", 0, 5, source: 0), Fixture.piece("b", "B", 5, 10, source: 1),
        Fixture.piece("c", "C", 10, 15, source: 0), Fixture.piece("d", "D", 20, 25, source: 0)
    ])])
    let centred = Fixture.snapshot([Fixture.picture([
        Fixture.piece("a", "A", 0, 5.5, source: 0, tail: dissolve), Fixture.piece("b", "B", 4.5, 10, source: 0.5, head: dissolve),
        Fixture.piece("c", "C", 11, 16, source: 0), Fixture.piece("d", "D", 20, 25, source: 0)
    ])])
    let moved = receipt(before, centred)
    checkEqual(moved.moves.map(\.clip), ["c"], "a shot moved 1 s beside an added dissolve is a move; the shot after it stayed")
    checkClose(moved.moves.first?.shift, 1, "of 1 s")
    let packed = Fixture.snapshot([Fixture.picture([
        Fixture.piece("a", "A", 0, 5, source: 0, tail: dissolve), Fixture.piece("b", "B", 4, 9, source: 1, head: dissolve),
        Fixture.piece("c", "C", 9, 14, source: 0), Fixture.piece("d", "D", 19, 24, source: 0)
    ])])
    check(receipt(before, packed).moves.isEmpty, "a dissolve the magnet packed moves what follows by its overlap: explained")
}

/// V1: three shots; the middle one (28.25–33.25) linked to a voice on A2 and an effect on A5 that sits on it.
private func shotScene(shift: Double) -> EditSnapshot {
    Fixture.snapshot([
        Fixture.picture([Fixture.piece("p0", "P", 0, 28.25, source: 0), Fixture.piece("p1", "Q", 28.25 + shift, 33.25 + shift, source: 0, link: "g"),
                         Fixture.piece("p2", "R", 33.5, 44.75, source: 0)]),
        Fixture.sound([Fixture.piece("music", "MUSIC", 0, 44.75, source: 0, audioOnly: true)], lane: "a1", name: "A1"),
        Fixture.sound([Fixture.piece("voice", "VOICE", 28.25 + shift, 33.25 + shift, source: 0, link: "g", audioOnly: true)],
                      lane: "a2", name: "A2"),
        Fixture.sound([Fixture.piece("fx", "FX", 30 + shift, 31 + shift, source: 0, audioOnly: true)], lane: "a5", name: "A5")
    ])
}

private func checkShotMovedWithItsSounds() {
    let moved = receipt(shotScene(shift: 0), shotScene(shift: 0.2))
    check(!moved.isEmpty && !moved.summary.hasPrefix("No changes"), "a shot moved with its sounds is a change: \(moved.summary)")
    checkEqual(moved.moves.map(\.track), ["V1"], "one move: the shot; its voice and effect follow V1's picture")
    checkEqual(moved.moves.first?.edges.map { ($0 * 1000).rounded() / 1000 }, [28.45, 33.45],
               "both its edges moved (the shot after it stayed)")
    check(moved.spots.allSatisfy { $0.to - $0.from <= 2.0001 }, "each spot marks a moved edge, not the whole gap: \(moved.spots.map { [$0.from, $0.to] })")
    check(moved.spots.reduce(0) { $0 + $1.to - $1.from } <= 4.0001, "about 4 s to watch, not 34–45 s")
    check(moved.gaps.isEmpty, "a move removes no material: no hole")

    var alone = shotScene(shift: 0)
    alone.tracks[2].pieces[0].start += 0.2
    alone.tracks[2].pieces[0].end += 0.2
    let voice = receipt(shotScene(shift: 0), alone)
    checkEqual(voice.moves.map(\.track), ["A2"], "a voice moved on its own is a move of its own")
}

/// Acceptance 13.5 item 4 (case 4 on the episode): a shot moved 0.2 s takes the effect sitting on it along; the next effect on
/// that track, where V1 shows nothing (a V2 motion above), stayed, and is not listed moved +0.000 s: a shift the picture under a
/// run explains says nothing about the runs after it on its track.
private func checkEffectThatStayed() {
    func scene(shift: Double) -> EditSnapshot {
        Fixture.snapshot([
            Fixture.picture([Fixture.piece("p0", "P", 0, 28.25, source: 0), Fixture.piece("p1", "Q", 28.25 + shift, 33.25 + shift, source: 0),
                             Fixture.piece("p2", "R", 43.75, 49.25, source: 0)]),
            Fixture.picture([Fixture.piece("motion", "M", 33.25, 43.75, source: 0)], lane: "v2", name: "V2"),
            Fixture.sound([Fixture.piece("fx1", "FX1", 31.935 + shift, 35.946 + shift, source: 0, audioOnly: true),
                           Fixture.piece("fx2", "FX2", 39.665, 43.676, source: 0, audioOnly: true)], lane: "a5", name: "A5")
        ])
    }
    let moved = receipt(scene(shift: 0), scene(shift: 0.2))
    checkEqual(moved.moves.map(\.track), ["V1"], "only the shot is listed moved, not the effect that stayed")
    check(moved.spots.reduce(0) { $0 + $1.to - $1.from } <= 4.0001, "4 s to watch: the shot's two edges (\(moved.spots.map { [$0.from, $0.to] }))")

    // The fresh review of round 2d: a ripple delete inside the first shot moves the rest 1 s earlier, and the third shot's tail
    // is trimmed too (no shift known under it). Its effect, carried along like the one on the second shot, is no move.
    func shots(_ second: Double, _ third: Double, thirdEnd: Double) -> [SnapshotPiece] {
        [Fixture.piece("s1", "S", 0, 10, source: 0), Fixture.piece("s2", "T", second, second + 10, source: 0),
         Fixture.piece("s3", "U", third, thirdEnd, source: 0)]
    }
    let before = Fixture.snapshot([Fixture.picture(shots(10, 20, thirdEnd: 30)),
                                   Fixture.sound([Fixture.piece("fx1", "FX1", 12, 13, source: 0, audioOnly: true),
                                                  Fixture.piece("fx2", "FX2", 22, 23, source: 0, audioOnly: true)], lane: "a5", name: "A5")])
    var cut = shots(9, 19, thirdEnd: 28.5)
    cut.replaceSubrange(0...0, with: [Fixture.piece("s1", "S", 0, 4, source: 0), Fixture.piece("s1b", "S", 4, 9, source: 5)])
    let after = Fixture.snapshot([Fixture.picture(cut),
                                  Fixture.sound([Fixture.piece("fx1", "FX1", 11, 12, source: 0, audioOnly: true),
                                                 Fixture.piece("fx2", "FX2", 21, 22, source: 0, audioOnly: true)], lane: "a5", name: "A5")])
    checkEqual(receipt(before, after).moves.map(\.track), [], "effects carried along with their shots are no move")
}

private func checkHoles() {
    let narration = Fixture.sound([Fixture.piece("n1", "N", 0, 2, source: 0, audioOnly: true),
                                   Fixture.piece("n2", "N", 2.3, 4, source: 2.3, audioOnly: true, own: SourceSpan(start: 2.3, end: 4)),
                                   Fixture.piece("n3", "N", 4.4, 6, source: 4.4, audioOnly: true)], lane: "a1", name: "A1")
    let picture = Fixture.picture([Fixture.piece("v", "V", 0, 6, source: 0)])
    let before = Fixture.snapshot([picture, narration])
    var deleted = before
    deleted.tracks[1].pieces.remove(at: 1)
    let hole = receipt(before, deleted)
    checkEqual(hole.gaps.map(\.track), ["A1"], "a sentence deleted without a ripple leaves a hole on its track")
    checkClose(hole.gaps.first?.before, 0.7, "it had 0.7 s with nothing heard there")
    checkClose(hole.gaps.first?.after, 2.4, "it has 2.4 s now")
    checkClose(hole.gaps.first?.at.start, 2, "from the sentence before")
    check(hole.moves.isEmpty, "nothing moved")
    check(hole.summary.contains("gap(s) changed"), "the summary names the hole: \(hole.summary)")
    check(hole.spots.allSatisfy { $0.to - $0.from <= 3.7001 }, "the spot is where the sentence was, not the whole hole: \(hole.spots.map { [$0.from, $0.to] })")

    // A ripple delete on V1: the shots after it move up (explained), the narration on them follows V1: no move, no hole.
    let shots = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("b", "B", 5, 10, 0), ("c", "C", 10, 15, 0)])
        + [Fixture.sound([Fixture.piece("n", "N", 11, 14, source: 0, audioOnly: true)], lane: "a1", name: "A1")])
    let rippled = Fixture.snapshot(Fixture.talkingHead([("a", "A", 0, 5, 0), ("c", "C", 5, 10, 0)])
        + [Fixture.sound([Fixture.piece("n", "N", 6, 9, source: 0, audioOnly: true)], lane: "a1", name: "A1")])
    let ripple = receipt(shots, rippled)
    check(ripple.moves.isEmpty, "a ripple delete moves what follows it, explained; the narration follows V1 (\(ripple.moves.map(\.track)))")
    check(ripple.gaps.isEmpty, "and closes its hole: none is named")
    checkEqual(ripple.unchanged.moved, 3, "the shot after it (picture and sound) and the narration are moved, unchanged")
}
