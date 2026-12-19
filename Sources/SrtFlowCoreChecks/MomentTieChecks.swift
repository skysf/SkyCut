import Foundation
import SrtFlowCore

// The rules of what follows a code shot's moment, on plain values (MomentTies, docs/plans/2026-12-18-code-shots.md, section 6): a
// clip's anchor through its start and speed; on a moment within half a frame; upkeep (a change that moved the item off its moment drops
// the tie, one that left it on its moment or didn't move it keeps it); rule 14's plan (the shift, before 0:00, voice over voice once
// every move is made, a moment that is gone or unknown); the stored tie decoded leniently (out of range: no tie); and a tied line split
// in two gives its one tie to the half that holds its anchor (half-open), measured from that half's start.

func runMomentTieChecks() {
    let shot = UUID(), land = MomentTies.Key(shot: shot, moment: "land")
    checkEqual(MomentTies.anchorTime(clipStart: 10, sourceStart: 2, speed: 2, anchor: 4), 11, "a clip's anchor: start + (anchor − source start) / speed")
    check(MomentTies.onMoment(anchorTime: 3.01, momentTime: 3, offset: 0, epsilon: 1.0 / 48), "within half a frame is on the moment")
    check(!MomentTies.onMoment(anchorTime: 3.1, momentTime: 3, offset: 0, epsilon: 1.0 / 48), "a tenth of a second off is off it")
    check(MomentTies.keeps(anchorBefore: 3, anchorAfter: 3, momentAfter: 5, offset: 0, epsilon: 0.0005), "a change that didn't move the item keeps the tie, wherever the moment went")
    check(!MomentTies.keeps(anchorBefore: 3, anchorAfter: 4, momentAfter: 3, offset: 0, epsilon: 0.0005), "a change that moved it off its moment drops it")
    check(MomentTies.keeps(anchorBefore: 3, anchorAfter: 4, momentAfter: 4, offset: 0, epsilon: 0.0005), "one that moved it with its moment keeps it")
    check(!MomentTies.keeps(anchorBefore: 3, anchorAfter: nil, momentAfter: 3, offset: 0, epsilon: 0.0005), "an anchor that left the item drops it")

    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    let items = [MomentTies.Item(id: a, key: land, start: 2, end: 3, voice: false), MomentTies.Item(id: b, key: land, start: 0.2, end: 1, voice: false),
                 MomentTies.Item(id: c, key: land, start: 4, end: 6, voice: true), MomentTies.Item(id: d, key: .init(shot: shot, moment: "gone"), start: 1, end: 2, voice: false)]
    let plan = MomentTies.plan(items, before: [land: 3, .init(shot: shot, moment: "gone"): 1], after: [land: 2.5], voices: [(start: 3, end: 4)], epsilon: 0.0005)
    checkEqual(plan.moves[a], -0.5, "an item moves by its moment's shift")
    checkEqual(plan.stays[b], .beforeStart, "a move before 0:00 isn't made, and says why")
    checkEqual(plan.stays[c], .voiceOverVoice, "a voice that would land over another heard voice stays, and says why")
    checkEqual(plan.stays[d], .momentUnknown, "a moment that is gone after the change: the item stays, and says why")
    check(MomentTies.plan(items, before: [land: 3], after: [land: 3], voices: [], epsilon: 0.0005) == MomentTies.Plan(), "no shift, nothing planned")
    // Codex CXSHOTS4 C7: three voices in a row at 0, 1, 2; the first two tied to a moment that moves 1 s on, the third to one that
    // stays. The second would land on the third and stays; then the first would land on the second: it stays too. No voice overlaps.
    let other = MomentTies.Key(shot: shot, moment: "other")
    let row = [UUID(), UUID(), UUID()]
    let voices = [MomentTies.Item(id: row[0], key: land, start: 0, end: 1, voice: true), MomentTies.Item(id: row[1], key: land, start: 1, end: 2, voice: true),
                  MomentTies.Item(id: row[2], key: other, start: 2, end: 3, voice: true)]
    let crowd = MomentTies.plan(voices, before: [land: 3, other: 5], after: [land: 4, other: 5], voices: [], epsilon: 0.0005)
    check(crowd.moves.isEmpty && crowd.stays[row[0]] == .voiceOverVoice && crowd.stays[row[1]] == .voiceOverVoice,
          "a voice that stays takes its place back: the one behind it, which would land there, stays as well")

    let decoder = JSONDecoder()
    let good = #"{"shot":"\#(shot.uuidString)","moment":"land","anchor":0.5,"offset":0}"#
    check((try? decoder.decode(MomentTie.self, from: Data(good.utf8))) == MomentTie(shot: shot, moment: "land", anchor: 0.5, offset: 0), "a tie round-trips")
    let huge = #"{"shot":"\#(shot.uuidString)","moment":"land","anchor":1e20,"offset":0}"#
    check((try? decoder.decode(MomentTie.self, from: Data(huge.utf8))) == nil, "a tie out of range doesn't read (its owner reads no tie)")

    // A line [10, 14) tied with its 1.5 s (11.5 s) on 'land': split at 11 the second half takes it (0.5 s into it); at 12 the first keeps
    // it; exactly at 11.5 the second half takes it at its start.
    for (at, half, anchor) in [(11.0, 1, 0.5), (12.0, 0, 1.5), (11.5, 1, 0.0)] {
        let cue = SubtitleCue(start: 10, end: 14, text: "boom"), newID = UUID()
        var original = SubtitleDocumentModel(format: .srt)
        original.cues = [cue]
        var companion = SubtitleCompanion(origin: .imported)
        companion.cueMeta[cue.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: shot, moment: "land", anchor: 1.5, offset: 0.2))
        let split = SubtitleTrackEditing.splitCue(id: cue.id, at: at, newID: newID, original: &original, companion: &companion)
        let ties = [companion.cueMeta[cue.id]?.tie, companion.cueMeta[newID]?.tie]
        check(split && ties[half] == MomentTie(shot: shot, moment: "land", anchor: anchor, offset: 0.2) && ties[1 - half] == nil,
              "a tied line split at \(at) s gives its one tie to the half that holds its anchor, measured from that half's start")
    }
}
