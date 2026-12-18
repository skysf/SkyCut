import Foundation
import SrtFlowCore

// The rules of what follows a code shot's moment, on plain values (MomentTies, docs/plans/2026-12-18-code-shots.md, section 6): a
// clip's anchor through its start and speed; on a moment within half a frame; upkeep (a change that moved the item off its moment drops
// the tie, one that left it on its moment or didn't move it keeps it); rule 14's plan (the shift, before 0:00, voice over voice once
// every move is made, a moment that is gone or unknown); and the stored tie decoded leniently (out of range: no tie).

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

    let decoder = JSONDecoder()
    let good = #"{"shot":"\#(shot.uuidString)","moment":"land","anchor":0.5,"offset":0}"#
    check((try? decoder.decode(MomentTie.self, from: Data(good.utf8))) == MomentTie(shot: shot, moment: "land", anchor: 0.5, offset: 0), "a tie round-trips")
    let huge = #"{"shot":"\#(shot.uuidString)","moment":"land","anchor":1e20,"offset":0}"#
    check((try? decoder.decode(MomentTie.self, from: Data(huge.utf8))) == nil, "a tie out of range doesn't read (its owner reads no tie)")
}
