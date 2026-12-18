import Foundation
import SrtFlowShared

// The receipt's fixes (plan section 8): which are offered (only ones that keep every heard word: a cut moved into the measured
// pause next to it, a short fade at a loud hard cut, a picture's sound slid back in step as before the round) and which are held
// and why; and the dry run's test (EditFixes.refusal): nothing beyond the fix's own span, no hands-off range, no heard word
// changed, no gap in the picture, a pair really back in step.

func runFixChecks() {
    checkCutProposals()
    checkClickAndResyncProposals()
    checkDryRunRefusals()
    checkLinkedWords()
    checkAroundTheFix()
}

/// The take "T": words w0…w5, 0.3 s each, every 0.5 s from 0.5 s (pauses of 0.2 s between them), covered 0–10 s.
private let takeWords = WordRevision(revision: "r", assets: ["T": AssetWords(
    covered: [SourceSpan(start: 0, end: 10)],
    words: (0..<6).map { IndexWord(text: "w\($0)", start: 0.5 + 0.5 * Double($0), end: 0.8 + 0.5 * Double($0)) }
)])

/// A V1 cut between "a" (T up to `tail`) and "b" (U from 5 s), its outgoing side judged on speech with the judge's suggestion.
private func cutOnSpeech(tail: Double, suggestion: Double?, inPause: Bool = true, edge: SnapshotEdge = .hard) -> (EditDiff, EditCut) {
    let before = Fixture.snapshot(Fixture.talkingHead([("a", "T", 0, 9, 0)]))
    var tracks = Fixture.talkingHead([("a", "T", 0, tail, 0), ("b", "U", tail, tail + 2, 5)])
    if edge != .hard { tracks[1].pieces[0].tail = edge }
    let diff = Fixture.diff(before, Fixture.snapshot(tracks))
    var cut = EditCuts.exposed(diff).first { $0.track == "sound:main" && $0.place == .between }!
    cut.outgoing?.verdict = CutVerdict(kind: .onSpeech, word: "w1", suggestedAt: suggestion, suggestedSourceOut: suggestion,
                                       suggestedInPause: inPause, suggestedMediaTime: suggestion)
    cut.incoming?.verdict = CutVerdict(kind: .inPause)
    return (diff, cut)
}

private func proposals(_ made: (EditDiff, EditCut), words: WordRevision = takeWords, handsOff: [HandsOffRange] = []) -> ([FixProposal], [HeldFix]) {
    let found = EditFixes.propose(diff: made.0, cuts: [made.1], words: words, sync: [], handsOff: handsOff)
    return (found.proposed, found.held)
}

private func checkCutProposals() {
    // w1 is 1.0–1.3 s. A tail at 1.2 s: its midpoint (1.15) is heard; the pause after it (1.3–1.5) keeps it whole.
    let (whole, _) = proposals(cutOnSpeech(tail: 1.2, suggestion: 1.4))
    checkEqual(whole.map(\.fix.kind), [.cutIntoPause], "a heard word cut at its end is offered whole")
    checkEqual(whole.first?.fix.field, .sourceOut, "by the clip's out point")
    checkClose(whole.first?.fix.from, 1.2, "from where it is")
    checkClose(whole.first?.fix.to, 1.4, "into the pause")
    checkEqual(whole.first?.fix.word, "w1", "naming the word")
    checkEqual(whole.first?.media, SourceSpan(start: 1.2, end: 1.4), "its own span is what it adds")
    // A tail at 1.1 s: the midpoint is not heard, so the fragment goes, back into the pause before it.
    let (fragment, _) = proposals(cutOnSpeech(tail: 1.1, suggestion: 0.9))
    checkClose(fragment.first?.fix.to, 0.9, "a fragment not heard is taken out")
    // A suggestion past a midpoint would make a word heard that was not: held.
    let (_, adds) = proposals(cutOnSpeech(tail: 1.12, suggestion: 1.4))
    check(adds.first?.why.contains("words heard") == true, "a move that adds a word is held: \(adds)")
    let (_, quiet) = proposals(cutOnSpeech(tail: 1.2, suggestion: 1.4, inPause: false))
    check(quiet.first?.why.contains("pause") == true, "a suggestion outside a measured pause is held: \(quiet)")
    let (_, far) = proposals(cutOnSpeech(tail: 1.2, suggestion: 1.6))
    check(far.first?.why.contains("0.3 s") == true, "beyond the judge's reach is held: \(far)")
    let (_, none) = proposals(cutOnSpeech(tail: 1.2, suggestion: nil))
    check(none.first?.why.contains("no better place") == true, "no suggestion is held: \(none)")
    let (_, unknown) = proposals(cutOnSpeech(tail: 1.2, suggestion: 1.4),
                                 words: WordRevision(revision: "r", assets: ["T": AssetWords(covered: [SourceSpan(start: 0, end: 1.25)],
                                                                                          words: takeWords.assets["T"]!.words)]))
    check(unknown.first?.why.contains("not known") == true, "words not known where it moves are held: \(unknown)")
    let (_, soft) = proposals(cutOnSpeech(tail: 1.2, suggestion: 1.4, edge: SnapshotEdge(fade: 0.1)))
    check(soft.first?.why.contains("fade or transition") == true, "a cut with a fade is held: \(soft)")
    let byHand = [HandsOffRange(asset: "T", file: "/elsewhere", source: SourceSpan(start: 1.3, end: 2))]
    let (_, touched) = proposals(cutOnSpeech(tail: 1.2, suggestion: 1.4), handsOff: byHand)
    check(touched.first?.why.contains("by hand") == true, "a move into what the person changed by hand is held: \(touched)")
}

private func checkClickAndResyncProposals() {
    // A hard cut: loud on the outgoing side (-20 dB), quiet on the incoming (-60 dB): one short fade, on the loud side.
    var (diff, cut) = cutOnSpeech(tail: 1.2, suggestion: 1.4)
    cut.outgoing?.verdict = CutVerdict(kind: .onSound)
    cut.outgoing?.levelDB = -20
    cut.incoming?.levelDB = -60
    let clicks = EditFixes.propose(diff: diff, cuts: [cut], words: takeWords, sync: [], handsOff: []).proposed
    checkEqual(clicks.map(\.fix.field), [.fadeOut], "a loud hard cut gets a fade on its loud side only")
    checkClose(clicks.first?.fix.to, 0.01, "the short fade")
    checkEqual(clicks.first?.media, SourceSpan(start: 1.19, end: 1.2), "its span is the fade's window")

    // A picture and its own (separated) sound, linked; the round slid the sound 0.1 s late.
    func pair(sound start: Double, source: Double = 0, end: Double? = nil) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "T", 0, 9, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("s", "T", start, end ?? start + 9, source: source, link: "g", audioOnly: true)],
                                        lane: "a1", name: "A1")])
    }
    let slid = Fixture.diff(pair(sound: 0), pair(sound: 0.1))
    let sync = EditPairs.check(slid).sync
    let resync = EditFixes.propose(diff: slid, cuts: [], words: takeWords, sync: sync, handsOff: []).proposed
    checkEqual(resync.map(\.fix.kind), [.resync], "a sound slid out of step is offered back")
    checkClose(resync.first?.fix.to, 0, "to where it was before the round")
    let trimmed = Fixture.diff(pair(sound: 0), pair(sound: 0.1, end: 8))
    let held = EditFixes.propose(diff: trimmed, cuts: [], words: takeWords, sync: EditPairs.check(trimmed).sync, handsOff: []).held
    check(held.first?.why.contains("trimmed") == true, "a sound also trimmed this round is held: \(held)")
}

private func checkDryRunRefusals() {
    let fix = FixProposal(fix: ReceiptFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 1.2, clip: "a", field: .sourceOut,
                                          from: 1.2, to: 1.4, word: "w1", why: ""),
                          asset: "T", file: "/media/T.mov", media: SourceSpan(start: 1.2, end: 1.4))
    let allowed = [HandsOffRange(asset: "T", file: "/media/T.mov", source: SourceSpan(start: 1.2, end: 1.4))]
    // "U" has known words too (none near its head), as a fix's media must (Codex CXRCPT5 finding 1).
    let words = WordRevision(revision: "r", assets: ["T": takeWords.assets["T"]!,
                                                     "U": AssetWords(covered: [SourceSpan(start: 0, end: 10)], words: [])])
    func refusal(_ before: [SnapshotTrack], _ after: [SnapshotTrack], handsOff: [HandsOffRange] = [],
                 clips: Set<String> = ["a"], allowed: [HandsOffRange]? = nil, proposal: FixProposal? = nil) -> String? {
        EditFixes.refusal(proposal ?? fix, dryRun: Fixture.diff(Fixture.snapshot(before), Fixture.snapshot(after)),
                          allowed: allowed ?? fixAllowed, clips: clips, words: words, handsOff: handsOff, roundBefore: nil)?.text
    }
    let fixAllowed = allowed
    let start = Fixture.talkingHead([("a", "T", 0, 1.2, 0), ("b", "U", 1.2, 3.2, 5)])
    // The tail moved 0.2 s later; the magnet rippled what follows: its own span only.
    let rippled = Fixture.talkingHead([("a", "T", 0, 1.4, 0), ("b", "U", 1.4, 3.4, 5)])
    check(refusal(start, rippled) == nil, "a cut moved with a ripple behind it passes: \(refusal(start, rippled) ?? "")")
    let trimmedToo = Fixture.talkingHead([("a", "T", 0, 1.4, 0), ("b", "U", 1.4, 3.2, 5.2)])
    check(refusal(start, trimmedToo)?.contains("own span") == true, "the other side changed too: refused")
    check(refusal(start, rippled, handsOff: [HandsOffRange(asset: "T", file: "", source: SourceSpan(start: 1.3, end: 2))])?
          .contains("by hand") == true, "into a hands-off range: refused")
    let wider = [HandsOffRange(asset: "T", file: "/media/T.mov", source: SourceSpan(start: 1.2, end: 1.8))]
    let pastAWord = Fixture.talkingHead([("a", "T", 0, 1.8, 0), ("b", "U", 1.8, 3.8, 5)])
    check(refusal(start, pastAWord, allowed: wider)?.contains("words heard") == true, "a move that adds w2 is refused")
    let gap = Fixture.talkingHead([("a", "T", 0, 1.0, 0), ("b", "U", 1.2, 3.2, 5)])
    check(refusal(start, gap, allowed: [HandsOffRange(asset: "T", file: "", source: SourceSpan(start: 1.0, end: 1.2))])?
          .contains("gap") == true, "a trim that leaves black on V1 (magnet off) is refused")
    // A cut moved by the incoming clip's in point: its start stays, its body slips; only the head's seconds count.
    let head = FixProposal(fix: ReceiptFix(id: "f2", kind: .cutIntoPause, track: "V1", at: 2, clip: "b", field: .sourceIn,
                                           from: 1.2, to: 1.0, word: nil, why: ""),
                           asset: "U", file: "/media/U.mov", media: SourceSpan(start: 1.0, end: 1.2))
    let headAllowed = [HandsOffRange(asset: "U", file: "/media/U.mov", source: SourceSpan(start: 1.0, end: 1.2))]
    let slipFrom = Fixture.talkingHead([("a", "T", 0, 2, 0), ("b", "U", 2, 4, 1.2)])
    let slipTo = Fixture.talkingHead([("a", "T", 0, 2, 0), ("b", "U", 2, 4.2, 1.0)])
    check(refusal(slipFrom, slipTo, clips: ["b"], allowed: headAllowed, proposal: head) == nil,
          "a head slipped in place counts only its own seconds: \(refusal(slipFrom, slipTo, clips: ["b"], allowed: headAllowed, proposal: head) ?? "")")
    check(refusal(slipFrom, slipTo, clips: [], allowed: headAllowed, proposal: head)?.contains("own span") == true,
          "the same change on a clip the fix doesn't edit is beyond its span")
}

/// Codex CXRCPT5 finding 1: a tail moved from 1.1 to 0.9 s (taking out the fragment of "w1") also trims the linked microphone,
/// whose word "mic" (0.61–1.06 s, its midpoint still heard) the new edge would cut: held; held too when the microphone's words
/// aren't known. Every sound whose window the fix moves is held to the proposal's word test. Codex CXRCPT6 finding 5: the same
/// microphone saved as ambience or music still keeps its known word; the role only spares it words where none are known.
private func checkLinkedWords() {
    let fix = FixProposal(fix: ReceiptFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 1.1, clip: "a", field: .sourceOut,
                                          from: 1.1, to: 0.9, word: "w1", why: ""),
                          asset: "T", file: "/media/T.mov", media: SourceSpan(start: 0.9, end: 1.1))
    func linked(_ tail: Double, micRole: String?) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("a", "T", 0, tail, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("a", "T", 0, tail, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("m", "M", 0, tail, source: 0, link: "g", audioOnly: true, role: micRole)],
                                        lane: "a1", name: "A1")])
    }
    let allowed = [HandsOffRange(asset: "T", file: "/media/T.mov", source: SourceSpan(start: 0.9, end: 1.1)),
                   HandsOffRange(asset: "M", file: "/media/M.mov", source: SourceSpan(start: 0.9, end: 1.1))]
    let mic = AssetWords(covered: [SourceSpan(start: 0, end: 10)], words: [IndexWord(text: "mic", start: 0.61, end: 1.06)])
    let known = WordRevision(revision: "r", assets: ["T": takeWords.assets["T"]!, "M": mic])
    func refusal(_ words: WordRevision, micRole: String? = nil) -> HeldFix.Reason? {
        EditFixes.refusal(fix, dryRun: Fixture.diff(linked(1.1, micRole: micRole), linked(0.9, micRole: micRole)), allowed: allowed,
                          clips: ["a", "m"], words: words, handsOff: [], roundBefore: nil)
    }
    checkEqual(refusal(known), .wouldChangeWords("mic"), "a linked microphone's word cut by the moved edge holds the fix")
    checkEqual(refusal(takeWords), .wordsNotKnown, "a linked microphone whose words aren't known holds the fix")
    for role in ["ambience", "music"] {
        checkEqual(refusal(known, micRole: role), .wouldChangeWords("mic"), "a linked \(role) sound's known word cut by the moved edge holds the fix")
        checkEqual(refusal(takeWords, micRole: role), nil, "a linked \(role) sound needs no words where none are known")
    }
}

/// Codex CXRCPT5 finding 2 and its note on sound shaping: a fix never adds drift or moves another seam. A separated sound's in
/// point moved from 1.1 to 1.3 s with Linkage off slips its body 0.2 s ahead of its picture and opens a gap before the next
/// sound: held. A resync of a sound that has a 300 ms fade at its head: held. Codex CXRCPT6 finding 6: a pair already 100 ms
/// apart whose in point fix would make it 300 ms: held too.
private func checkAroundTheFix() {
    // The picture on V1 (0–10 s of "T"); its own sound on A1 from 1.1 s, in step, then another file's sound touching it at 5 s.
    func separated(in point: Double, link: String? = "g") -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "T", 0, 10, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("s", "T", 1.1, 5 - (point - 1.1), source: point, link: link, audioOnly: true),
                                         Fixture.piece("n", "U", 5, 7, source: 0, audioOnly: true)], lane: "a1", name: "A1")])
    }
    let head = FixProposal(fix: ReceiptFix(id: "f1", kind: .cutIntoPause, track: "A1", at: 1.1, clip: "s", field: .sourceIn,
                                           from: 1.1, to: 1.3, word: nil, why: ""),
                           asset: "T", file: "/media/T.mov", media: SourceSpan(start: 1.1, end: 1.3))
    // A fragment (0.9–1.2 s, its midpoint not heard) goes; the next word starts at 1.4 s: no heard word changes.
    let words = WordRevision(revision: "r", assets: ["T": AssetWords(covered: [SourceSpan(start: 0, end: 10)],
                                                                     words: [IndexWord(text: "x", start: 0.9, end: 1.2),
                                                                             IndexWord(text: "y", start: 1.4, end: 1.7)])])
    func slip(link: String?) -> HeldFix.Reason? {
        EditFixes.refusal(head, dryRun: Fixture.diff(separated(in: 1.1, link: link), separated(in: 1.3, link: link)),
                          allowed: [HandsOffRange(asset: "T", file: "/media/T.mov", source: SourceSpan(start: 1.1, end: 1.3))],
                          clips: ["s"], words: words, handsOff: [], roundBefore: nil)
    }
    let slipped = slip(link: "g")
    check(slipped?.text.contains("out of step") == true, "an in point that slips a separated sound ahead of its picture is held: \(String(describing: slipped))")
    let unlinked = slip(link: nil)   // no pair to drift: the gap it opens before the next sound is enough
    check(unlinked?.text.contains("A1 gap") == true, "an in point that opens a gap at the sound's other seam is held: \(String(describing: unlinked))")

    // The picture (1.1–5 s of "T") and its own sound with the same edges, its media 0.1 s ahead already (100 ms of lead): an
    // in point moved from 1.2 to 1.4 s would make it 300 ms.
    func leading(in point: Double) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "T", 1.1, 5, source: 1.1, link: "g")]),
                          Fixture.sound([Fixture.piece("s", "T", 1.1, 5 - (point - 1.2), source: point, link: "g", audioOnly: true)],
                                        lane: "a1", name: "A1")])
    }
    let lead = FixProposal(fix: ReceiptFix(id: "f1", kind: .cutIntoPause, track: "A1", at: 1.1, clip: "s", field: .sourceIn,
                                           from: 1.2, to: 1.4, word: nil, why: ""),
                           asset: "T", file: "/media/T.mov", media: SourceSpan(start: 1.2, end: 1.4))
    let further = EditFixes.refusal(lead, dryRun: Fixture.diff(leading(in: 1.2), leading(in: 1.4)),
                                    allowed: [HandsOffRange(asset: "T", file: "/media/T.mov", source: SourceSpan(start: 1.2, end: 1.4))],
                                    clips: ["s"], words: words, handsOff: [], roundBefore: nil)
    check(further?.text.contains("out of step") == true,
          "a fix that would add drift to a pair already out of step is held: \(String(describing: further))")

    // A picture (0–10 s) and its own sound (9 s of it) the round slid 0.1 s late; the sound fades in over 300 ms.
    func pair(sound start: Double) -> EditSnapshot {
        Fixture.snapshot([Fixture.picture([Fixture.piece("p", "T", 0, 10, source: 0, link: "g")]),
                          Fixture.sound([Fixture.piece("s", "T", start, start + 9, source: 0, head: SnapshotEdge(fade: 0.3), link: "g",
                                                       audioOnly: true)], lane: "a1", name: "A1")])
    }
    let slid = Fixture.diff(pair(sound: 0), pair(sound: 0.1))
    let resync = EditFixes.propose(diff: slid, cuts: [], words: takeWords, sync: EditPairs.check(slid).sync, handsOff: []).proposed
    let shaped = resync.first.flatMap { proposal in
        EditFixes.refusal(proposal, dryRun: Fixture.diff(pair(sound: 0.1), pair(sound: 0)),
                          allowed: [HandsOffRange(asset: "T", file: "/media/T.mov", source: SourceSpan(start: 0, end: 9))],
                          clips: ["s"], words: takeWords, handsOff: [], roundBefore: pair(sound: 0))
    }
    check(resync.count == 1 && shaped == .softEdge, "a resync of a sound with a fade at its head is held: \(resync.map(\.fix)), \(String(describing: shaped))")
}
