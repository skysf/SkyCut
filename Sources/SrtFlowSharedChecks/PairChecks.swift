import Foundation
import SrtFlowShared

// Pairs and drift, and replaced sound (docs/plans/2026-12-17-edit-receipt.md 4.3): a separated sound that stays with its
// picture is in step; a picture moved without its sound drifts (also once they no longer overlap); a J/L cut moves an edge,
// not the mapping; a speed change drifts; a voice change (own sound muted, another file's voice and stem in the group) needs
// a look, and one that starts 100 ms early is unverified.

func runPairChecks() {
    checkDrift()
    checkRepeatedPairs()
    checkReplacedSound()
}

/// Two playbacks of the same take, each a picture on V1 linked to its own sound on A1 (Codex CXRCPT1 finding 10).
private func twins(first: Double, sounds: (String, String) = ("g1", "g2")) -> EditSnapshot {
    Fixture.snapshot([
        Fixture.picture([Fixture.piece("p1", "A", first, first + 10, source: 0, link: "g1"),
                         Fixture.piece("p2", "A", 20, 30, source: 0, link: "g2")].sorted { $0.start < $1.start }),
        Fixture.sound([], lane: "main"),
        Fixture.sound([Fixture.piece("s1", "A", 0, 10, source: 0, link: sounds.0, audioOnly: true),
                       Fixture.piece("s2", "A", 20, 30, source: 0, link: sounds.1, audioOnly: true)], lane: "a1", name: "A1")
    ])
}

private func checkRepeatedPairs() {
    // The first picture moved away from its sound; the second pair stays aligned and must not stand in for it.
    let moved = EditPairs.check(Fixture.diff(twins(first: 0), twins(first: 40)))
    checkEqual(moved.sync.filter { $0.status == .drift }.map(\.picture), ["p1"], "of two repeated pairs, the one whose picture moved drifts")
    checkClose(moved.sync.first { $0.status == .drift }?.offsetAfter, -40, "its sound now plays 40 s early against it")
    check(!moved.sync.contains { $0.picture == "p2" }, "the pair that stayed is not reported")

    // Codex CXRCPT2 F: the linked picture moved away while an unlinked copy is laid where it was: the copy never stands in.
    let before = separated(picture: (10, 20, 0), sound: (10, 20, 0))
    var copied = separated(picture: (40, 50, 0), sound: (10, 20, 0))
    copied.tracks.append(Fixture.picture([Fixture.piece("copy", "A", 10, 20, source: 0)], lane: "v2", name: "V2"))
    let masked = EditPairs.check(Fixture.diff(before, copied))
    checkEqual(masked.sync.filter { $0.status == .drift }.map(\.picture), ["v"], "a copy laid where the picture was does not hide its drift")

    // Partners swapped between two joined pieces of one take: the runs stay alike, clip by clip the links don't.
    func joined(_ links: (String, String)) -> EditSnapshot {
        Fixture.snapshot([
            Fixture.picture([Fixture.piece("p1", "A", 0, 5, source: 0, link: "g1"), Fixture.piece("p2", "A", 5, 10, source: 5, link: "g2")]),
            Fixture.sound([], lane: "main"),
            Fixture.sound([Fixture.piece("s1", "A", 0, 5, source: 0, link: links.0, audioOnly: true),
                           Fixture.piece("s2", "A", 5, 10, source: 5, link: links.1, audioOnly: true)], lane: "a1", name: "A1")
        ])
    }
    let swappedPieces = EditPairs.check(Fixture.diff(joined(("g1", "g2")), joined(("g2", "g1"))))
    checkEqual(Set(swappedPieces.sync.map { "\($0.picture)-\($0.sound)-\($0.status.rawValue)" }), ["p1-s1-unlinked", "p2-s2-unlinked"],
               "partners swapped between joined pieces are unlinked, clip by clip")

    // Partners swapped between the two repeats: each still plays in step, but no longer with its own partner.
    let swapped = EditPairs.check(Fixture.diff(twins(first: 0), twins(first: 0, sounds: ("g2", "g1"))))
    checkEqual(Set(swapped.sync.map(\.status)), [.unlinked], "link partners swapped between repeats are reported unlinked")
    checkEqual(swapped.sync.count, 2, "both pairs")
    checkEqual(swapped.unsettled.count, 4, "and none of their runs is counted unchanged")
}

/// V1 picture "v" (muted, so only its separated sound "s" on A1 is heard) and its sound, linked.
private func separated(picture: (Double, Double, Double), sound: (Double, Double, Double), speed: Double = 1) -> EditSnapshot {
    Fixture.snapshot([
        Fixture.picture([Fixture.piece("v", "A", picture.0, picture.1, source: picture.2, speed: speed, link: "g")]),
        Fixture.sound([], lane: "main"),
        Fixture.sound([Fixture.piece("s", "A", sound.0, sound.1, source: sound.2, speed: speed, link: "g", audioOnly: true)],
                      lane: "a1", name: "A1")
    ])
}

private func checkDrift() {
    let before = separated(picture: (10, 20, 0), sound: (10, 20, 0))
    let together = separated(picture: (5, 15, 0), sound: (5, 15, 0))
    check(EditPairs.check(Fixture.diff(before, together)).sync.isEmpty, "picture and sound moved together stay in step")

    let apart = separated(picture: (11, 21, 0), sound: (10, 20, 0))
    let drift = EditPairs.check(Fixture.diff(before, apart))
    checkEqual(drift.sync.map(\.status), [.drift], "a picture moved 1 s without its sound drifts")
    checkClose(drift.sync.first?.offsetAfter, -1, "the sound now plays 1 s early against its picture")
    checkClose(drift.sync.first?.offsetBefore, 0, "it was in step before")
    check(drift.unsettled.count == 2, "both runs of a drifted pair are unsettled (never unchanged)")

    let far = separated(picture: (40, 50, 0), sound: (10, 20, 0))
    checkEqual(EditPairs.check(Fixture.diff(before, far)).sync.map(\.status), [.drift],
               "a picture moved so far that the two no longer overlap still drifts")

    // J cut: the sound starts 1 s earlier (its source too), the mapping stays.
    check(EditPairs.check(Fixture.diff(separated(picture: (10, 20, 1), sound: (10, 20, 1)),
                                       separated(picture: (10, 20, 1), sound: (9, 20, 0)))).sync.isEmpty,
          "a J cut moves the sound's edge and keeps the mapping: no drift")

    let faster = separated(picture: (10, 15, 0), sound: (10, 15, 0), speed: 2)
    var mixed = faster
    mixed.tracks[2].pieces[0].speed = 1
    mixed.tracks[2].pieces[0].end = 20
    let speed = EditPairs.check(Fixture.diff(faster, mixed))
    check(speed.sync.first?.speedChanged == true, "a sound slowed apart from its picture drifts by speed")
}

private func checkReplacedSound() {
    // V1 clip with its own embedded sound, then a voice change: muted (not heard), a voice and a stem in its link group.
    let before = Fixture.snapshot([
        Fixture.picture([Fixture.piece("v", "A", 0, 10, source: 0)]),
        Fixture.sound([Fixture.piece("v", "A", 0, 10, source: 0)])
    ])
    func changed(voiceStart: Double) -> EditSnapshot {
        Fixture.snapshot([
            Fixture.picture([Fixture.piece("v", "A", 0, 10, source: 0, link: "g")]),
            Fixture.sound([]),
            Fixture.sound([Fixture.piece("voice", "VOICE", voiceStart, 10, source: 0, link: "g", audioOnly: true)], lane: "a1", name: "A1"),
            Fixture.sound([Fixture.piece("stem", "STEM", 0, 10, source: 0, link: "g", audioOnly: true)], lane: "a2", name: "A2")
        ])
    }
    let landed = EditPairs.check(Fixture.diff(before, changed(voiceStart: 0)))
    checkEqual(landed.replaced.map(\.status), [.needsLook], "a voice change over its picture needs a look")
    checkEqual(landed.replaced.first?.sounds.sorted(), ["stem", "voice"], "both new sounds are named")
    let early = EditPairs.check(Fixture.diff(before, changed(voiceStart: 0.1)))
    checkEqual(early.replaced.map(\.status), [.unverified], "a replacement 100 ms off the picture's span is unverified")

    let music = Fixture.snapshot([
        Fixture.picture([Fixture.piece("v", "A", 0, 10, source: 0, link: "g")]),
        Fixture.sound([Fixture.piece("v", "A", 0, 10, source: 0, link: "g")]),
        Fixture.sound([Fixture.piece("m", "M", 0, 10, source: 0, link: "g", audioOnly: true)], lane: "a1", name: "A1")
    ])
    check(EditPairs.check(Fixture.diff(before, music)).replaced.isEmpty, "another sound under a picture whose own sound plays replaces nothing")
}
