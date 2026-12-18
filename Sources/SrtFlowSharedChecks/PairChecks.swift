import Foundation
import SrtFlowShared

// Pairs and drift, and replaced sound (docs/plans/2026-12-17-edit-receipt.md 4.3): a separated sound that stays with its
// picture is in step; a picture moved without its sound drifts (also once they no longer overlap); a J/L cut moves an edge,
// not the mapping; a speed change drifts; a voice change (own sound muted, another file's voice and stem in the group) needs
// a look, and one that starts 100 ms early is unverified; each piece against its own counterpart (CXRCPT3 F), of its own
// link group (CXRCPT4 2); a pair whose "before" holds it drifted is judged by the offset it is in step at (13.5 item 1).

func runPairChecks() {
    checkDrift()
    checkRepeatedPairs()
    checkPiecesApart()
    checkReplacedSound()
    checkKnownInStep()
}

/// Acceptance 13.5 item 1: another file's voice in its picture's link group, read once slid 0.2 s late, so the next read's
/// "before" holds it drifted, with the offset it is in step at (`EditReceipt.pairsInStep`). Put back (the resync applied, or
/// the slide undone) it is in step: no drift, nothing to slide back; left drifted, nothing new; slid further, drift against
/// the in-step offset, and its resync goes there and passes the dry run's test (not held as an offset set on purpose).
private func checkKnownInStep() {
    func voiced(at start: Double) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "A", 0, 10, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("v", "VOICE", start, start + 5, source: 0, link: "g", audioOnly: true)],
                                        lane: "a2", name: "A2")])
    }
    var drifted = voiced(at: 0.2)
    drifted.inStep = EditReceipt.make(diff: Fixture.diff(voiced(at: 0), drifted), cuts: [], words: .empty).pairsInStep
    checkEqual(drifted.inStep, [PairInStep(picture: "p", sound: "v", pictureAsset: "A", soundAsset: "VOICE", ratio: 1, offset: 0)],
               "the drift read notes the offset it was in step at, with the media and their speeds")
    let back = Fixture.diff(drifted, voiced(at: 0))
    let fixed = EditPairs.check(back)
    check(fixed.sync.isEmpty && fixed.unsettled.isEmpty, "put back in step, it reads in step: \(fixed.sync.map(\.why))")
    check(EditFixes.propose(diff: back, cuts: [], words: .empty, sync: fixed.sync, handsOff: []).proposed.isEmpty,
          "and nothing is offered to slide it back")
    check(EditPairs.check(Fixture.diff(drifted, voiced(at: 0.2))).sync.isEmpty, "left as the drift read found it: nothing new")
    let further = Fixture.diff(drifted, voiced(at: 0.3))
    let again = EditPairs.check(further)
    checkClose(again.sync.first?.inStepOffset, 0, "slid further: drift against the offset it is in step at")
    // Codex CXRCPT10 finding 3: 200 ms late before, 100 ms late now: the voice moved earlier, as the JSON says; its resync still
    // goes to the offset it is in step at.
    let closer = Fixture.diff(drifted, voiced(at: 0.1))
    let nearer = EditPairs.check(closer).sync.first
    check(nearer?.why.contains("100 ms earlier") == true && abs((nearer?.offsetBefore ?? 0) - 0.2) < 1e-9,
          "moved closer, it reads earlier than the 200 ms late before: \(nearer?.why ?? "nothing"), before \(nearer?.offsetBefore ?? .nan)")
    let toward = EditFixes.propose(diff: closer, cuts: [], words: .empty, sync: nearer.map { [$0] } ?? [], handsOff: []).proposed
    checkClose(toward.first?.fix.to, 0, "and its resync goes to where it is in step")
    let found = EditFixes.propose(diff: further, cuts: [], words: .empty, sync: again.sync, handsOff: [])
    checkClose(found.proposed.first?.fix.to, 0, "its resync slides it there (held: \(found.held.map(\.why)))")
    let test = found.proposed.first.flatMap { proposal in
        EditFixes.refusal(proposal, dryRun: Fixture.diff(voiced(at: 0.3), voiced(at: 0)),
                          allowed: [HandsOffRange(asset: "VOICE", file: "/media/VOICE.mov", source: SourceSpan(start: 0, end: 5))],
                          clips: ["v"], words: .empty, handsOff: [], roundBefore: drifted)
    }
    check(found.proposed.count == 1 && test == nil, "and passes the dry run's test: \(String(describing: test))")

    // The fresh review of round 2d: a stretch cut out of both after the drift read (cut_speech: the halves rippled, the right
    // ones new clips of a new link group), still out of step as before; the right voice then put back by hand reads in step.
    func cut(voiceAt start: Double) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "A", 0, 2, source: 0, link: "g"), Fixture.piece("p2", "A", 2, 9, source: 3, link: "g2")]),
                          Fixture.sound([Fixture.piece("v", "VOICE", 0.2, 2.2, source: 0, link: "g", audioOnly: true),
                                         Fixture.piece("v2", "VOICE", start, start + 2, source: 3, link: "g2", audioOnly: true)],
                                        lane: "a2", name: "A2")])
    }
    var halves = cut(voiceAt: 2.2)
    let split = Fixture.diff(drifted, halves)
    check(EditPairs.check(split).sync.isEmpty, "cut while drifted, both halves as before: nothing new")
    halves.inStep = PairInStep.merged(drifted.inStep, EditReceipt.make(diff: split, cuts: [], words: .empty).pairsInStep)
    let byHand = EditPairs.check(Fixture.diff(halves, cut(voiceAt: 2)))
    check(byHand.sync.isEmpty, "the right half's voice put back by hand reads in step: \(byHand.sync.map(\.why))")

    // Codex CXRCPT10 finding 2: the voice's file replaced under the same clip (another file, from its own second 1, still at 0 s
    // on the timeline): the offset known for the old file doesn't hold for it. Slid 0.2 s later, it goes back to 0 s, not 1 s.
    func replaced(at start: Double) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "A", 0, 10, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("v", "VOICE2", start, start + 5, source: 1, link: "g", audioOnly: true)],
                                        lane: "a2", name: "A2")])
    }
    var swapped = replaced(at: 0)
    swapped.inStep = drifted.inStep
    let later = Fixture.diff(swapped, replaced(at: 0.2))
    let resync = EditFixes.propose(diff: later, cuts: [], words: .empty, sync: EditPairs.check(later).sync, handsOff: []).proposed
    checkClose(resync.first?.fix.to, 0, "a replaced file's pair goes back to its own offset: the voice to 0 s (\(resync.map(\.fix.to)))")
    // The fresh review of round 2e: the replaced file's offset, noted beside the old file's (the old one kept first, as a resync
    // from a since read notes it), is kept: the same clips playing another file are another pair.
    var replacedInStep = drifted.inStep[0]
    (replacedInStep.soundAsset, replacedInStep.offset) = ("VOICE2", -1)
    checkEqual(PairInStep.merged([replacedInStep], drifted.inStep).count, 2, "the old file's offset and the new file's are both kept")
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

/// Codex CXRCPT3 F: each piece is checked against its counterpart over the media both play, never vouched for by another
/// pair's overlap or left out because it is new.
private func checkPiecesApart() {
    // Two contiguous linked pairs (one run each side), the second picture moved from 5 s to 12 s.
    func contiguous(second: Double) -> EditSnapshot {
        Fixture.snapshot([
            Fixture.picture([Fixture.piece("p1", "A", 0, 5, source: 0, link: "g1"),
                             Fixture.piece("p2", "A", second, second + 5, source: 5, link: "g2")]),
            Fixture.sound([], lane: "main"),
            Fixture.sound([Fixture.piece("s1", "A", 0, 5, source: 0, link: "g1", audioOnly: true),
                           Fixture.piece("s2", "A", 5, 10, source: 5, link: "g2", audioOnly: true)], lane: "a1", name: "A1")
        ])
    }
    let moved = EditPairs.check(Fixture.diff(contiguous(second: 5), contiguous(second: 12)))
    checkEqual(moved.sync.map { "\($0.picture)-\($0.status.rawValue)" }, ["p2-drift"],
               "the second of two joined pairs moved away drifts; the first pair's overlap does not vouch for it")
    checkClose(moved.sync.first?.offsetAfter, -7, "its sound now plays 7 s early against it")
    check(moved.unsettled.contains("sound:a1#0"), "and the sound run is not counted unchanged (\(moved.unsettled.sorted()))")

    // A one-sided split, its second picture shifted 1 s, the sound left whole: the new half against the sound it is linked to.
    let whole = separated(picture: (0, 10, 0), sound: (0, 10, 0))
    var shifted = whole
    shifted.tracks[0].pieces = [Fixture.piece("v", "A", 0, 5, source: 0, link: "g"), Fixture.piece("v2", "A", 6, 11, source: 5, link: "g")]
    let oneSided = EditPairs.check(Fixture.diff(whole, shifted))
    checkEqual(oneSided.sync.map { "\($0.picture)-\($0.status.rawValue)" }, ["v2-drift"], "a split's new half shifted 1 s drifts")
    check(oneSided.unsettled.contains("sound:a1#0"), "and the sound run is not counted unchanged (\(oneSided.unsettled.sorted()))")

    // A plain split of picture and sound at one point stays in step with no noise, also when the halves don't join.
    var split = whole
    split.tracks[0].pieces = [Fixture.piece("v", "A", 0, 5, source: 0, link: "g"), Fixture.piece("v2", "A", 5, 10, source: 5, link: "g2")]
    split.tracks[2].pieces = [Fixture.piece("s", "A", 0, 5, source: 0, link: "g", audioOnly: true),
                              Fixture.piece("s2", "A", 5, 10, source: 5, link: "g2", audioOnly: true)]
    let plain = EditPairs.check(Fixture.diff(whole, split))
    check(plain.sync.isEmpty && plain.unsettled.isEmpty, "a plain split of picture and sound stays in step: \(plain.sync.map(\.why))")
    var apart = split
    apart.tracks[0].pieces[1].settings = "louder"
    apart.tracks[2].pieces[1].settings = "louder"
    let halves = EditPairs.check(Fixture.diff(whole, apart))
    check(halves.sync.isEmpty, "its halves checked apart (new pieces, linked) stay in step: \(halves.sync.map(\.why))")
    // Its sound deleted: nothing is left to play out of step. A new half still linked to the sound, which no longer plays that
    // half's media (trimmed off): its counterpart can't be resolved, so it is unverified and its run never unchanged.
    var silent = whole
    silent.tracks[2].pieces = []
    check(EditPairs.check(Fixture.diff(whole, silent)).sync.isEmpty, "a picture whose sound was deleted has nothing out of step")
    var trimmed = whole
    trimmed.tracks[0].pieces = [Fixture.piece("v", "A", 0, 5, source: 0, link: "g"),
                                Fixture.piece("v2", "A", 5, 10, source: 5, settings: "louder", link: "g")]
    trimmed.tracks[2].pieces = [Fixture.piece("s", "A", 0, 5, source: 0, link: "g", audioOnly: true)]
    let lonely = EditPairs.check(Fixture.diff(whole, trimmed))
    checkEqual(lonely.sync.map { "\($0.picture)-\($0.status.rawValue)" }, ["v2-unverified"],
               "a half linked to a sound that no longer plays its media is unverified")
    check(lonely.unsettled.contains("picture:main#1"), "and its run is not counted unchanged (\(lonely.unsettled.sorted()))")

    // Codex CXRCPT4 2: two contiguous linked pairs of one take, the first extended 0.5 s and the second rippled, or the second
    // one's source extended 0.5 s inward: the two pairs now share some media, but each picture plays with its own sound.
    func extended(first: Double, second: Double, secondSource: Double) -> EditSnapshot {
        let end = second + 10 - secondSource
        return Fixture.snapshot([
            Fixture.picture([Fixture.piece("p1", "A", 0, first, source: 0, link: "g1"),
                             Fixture.piece("p2", "A", second, end, source: secondSource, link: "g2")]),
            Fixture.sound([], lane: "main"),
            Fixture.sound([Fixture.piece("s1", "A", 0, first, source: 0, link: "g1", audioOnly: true),
                           Fixture.piece("s2", "A", second, end, source: secondSource, link: "g2", audioOnly: true)], lane: "a1", name: "A1")
        ])
    }
    let pairs = extended(first: 5, second: 5, secondSource: 5)
    for (after, what) in [(extended(first: 5.5, second: 5.5, secondSource: 5), "the first pair extended 0.5 s, the second rippled"),
                          (extended(first: 5, second: 5, secondSource: 4.5), "the second pair's source extended 0.5 s inward")] {
        let rippled = EditPairs.check(Fixture.diff(pairs, after))
        check(rippled.sync.isEmpty && rippled.unsettled.isEmpty,
              "\(what): each picture still plays with its own sound: \(rippled.sync.map { "\($0.picture)-\($0.sound): \($0.why)" })")
    }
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
