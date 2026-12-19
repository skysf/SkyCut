import Foundation
import SrtFlowShared

private typealias M = MomentCase

// Random rounds on a film whose truth is known (the fresh review's second pass over Codex CXSHOTS5's fix round, 2026-12-19). Every clip
// remembers which placed clip it is a part of, through splits, joins, trims, cuts and pastes, deletes, new copies of the same file, ties,
// unties and re-renders that move the moments (with Linkage and without). The receipt sees only the two states.
// - A narration, its file used once: the ties made, removed and changed, what is off its moment or gone and what followed are exactly
//   what happened (`truth`).
// - An effect, its file used many times: its copies can't be told apart, so a round may read as less than what happened, never as more
//   ties lost than were, nor one whose very tie came back on a new clip (Codex CXSHOTS8 R1).
// - Both: what the receipt claims holds in the state it names. Who is tied is tied; who is untied is there and isn't tied to it, who is off
//   a moment doesn't sit on it either; who is gone was tied and isn't there; nothing twice, and one copy never stands for two. Every moment
//   that moved is told with both its times, what followed with its moment's shift, and what is tied and off its moment by how much, unless
//   it was off by as much already. A clip that followed is in no move and no change (Codex CXSHOTS8 R2), and where nothing but the page
//   changed nothing is said of the tracks.
// Not judged: `why` something is off, the spots' and rows' words, lines and translations, pictures, more than one shot (hand-written checks).
// Seeded: the same rounds every time. Times sit on grids of their own (moments on halves, clips beside them), so nothing untied ever sits
// on a moment by chance.

func runReceiptMomentRoundsChecks() {
    var told = 0, wrong: [String] = []
    for film in 0..<60 {
        var dice = Dice(state: UInt64(film) &* 7_919), next = 0, now = Film.start()
        for round in 0..<8 {
            let before = now
            // Every fourth round only draws the page again, its moments past each other too.
            let only = dice.roll(4) == 0 ? Film.drawAgain : nil
            for _ in 0...dice.roll(5) { now.play(&dice, &next, only: only) }
            let receipt = M.receipt(before.snapshot(), now.snapshot())
            told += receipt.moments == nil ? 0 : 1
            for problem in problems(receipt, before, now) { wrong.append("film \(film), round \(round): \(problem)\n      from \(before)\n      to   \(now)") }
        }
    }
    check(wrong.isEmpty, "random rounds read as what happened: \(wrong.count) wrong, first \(wrong.prefix(4).joined(separator: "\n   "))")
    check(told > 240, "most of the rounds say something about moments: \(told) of 480")
}

/// A small generator with the same throws every time (SplitMix64).
private struct Dice {
    var state: UInt64
    mutating func roll(_ sides: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(sides))
    }
}

private struct Film: CustomStringConvertible {
    struct Tie { var moment: String, offset: Double, anchor: Double }
    struct Clip {
        var id: String, file: String
        /// The placed clip it is a part of, whatever its id is now.
        var placed: Int
        /// Its track: new pieces and pasted clips stay on it.
        var lane = 1
        var start: Double, source: Double, length: Double
        var tie: Tie?
        func place(_ second: Double) -> Double { start + second - source }
        func plays(_ second: Double) -> Bool { second >= source - 1e-6 && second < source + length - 1e-6 }
    }

    var moments: [String: Double]
    var clips: [Clip]
    var render = 1

    /// Its moments, and each clip: what it is a part of, where it is, the seconds it plays, its tie.
    var description: String {
        func short(_ number: Double) -> String { String(format: "%.2f", number) }
        return moments.sorted { $0.key < $1.key }.map { "\($0.key) \(short($0.value))" }.joined(separator: " ") + " | " + clips.map { clip in
            "\(clip.id) (\(clip.file) \(clip.placed)) at \(short(clip.start)) plays \(short(clip.source))+\(short(clip.length))"
                + (clip.tie.map { " tied \($0.moment) \(short($0.offset)) by \(short($0.anchor))" } ?? "")
        }.joined(separator: ", ")
    }

    static func start() -> Film {
        let moments = ["a": 5.0, "b": 9.0, "c": 13.0, "d": 17.0, "e": 21.0]
        var clips = ["a", "b", "c", "d"].enumerated().map { tick("t\($0.offset)", placed: $0.offset, at: moments[$0.element]!, tie: $0.element) }
        clips.append(tick("t4", placed: 4, at: 11.35, tie: nil))
        clips.append(Clip(id: "t5", file: "tick", placed: 6, start: 21.05, source: 0.2, length: 0.2, tie: Tie(moment: "e", offset: 0.05, anchor: 0.2)))
        clips.append(Clip(id: "nar", file: "voice", placed: 5, lane: 2, start: 2.2, source: 0, length: 24, tie: Tie(moment: "e", offset: 0, anchor: 18.8)))
        return Film(moments: moments, clips: clips)
    }

    /// 0.4 s of the effect's file, its hit 0.1 s in at `at`.
    static func tick(_ id: String, placed: Int, at: Double, tie: String?) -> Clip {
        Clip(id: id, file: "tick", placed: placed, start: at - 0.1, source: 0, length: 0.4, tie: tie.map { Tie(moment: $0, offset: 0, anchor: 0.1) })
    }

    static let drawAgain = 15

    /// One thing a round may do (`only`: that one).
    mutating func play(_ dice: inout Dice, _ next: inout Int, only: Int? = nil) {
        next += 1
        let id = "c\(next)", name = moments.keys.sorted()[dice.roll(moments.count)], index = dice.roll(max(clips.count, 1))
        let what = only ?? dice.roll(16)
        guard !clips.isEmpty || what < 2 else { return }
        switch what {
        case 0: clips.append(Self.tick(id, placed: 1_000 + next, at: moments[name]!, tie: name))
        case 1: clips.append(Self.tick(id, placed: 1_000 + next, at: Double(3 + dice.roll(40)) + 0.35, tie: nil))
        case 2, 3:   // split: the tie goes with the piece that holds its second
            guard clips[index].length >= 1 else { return }
            var left = clips[index], right = left
            left.length = 0.5 * Double(1 + dice.roll(Int((left.length / 0.5).rounded()) - 1))
            (right.id, right.start, right.source, right.length) = (id, left.start + left.length, left.source + left.length, right.length - left.length)
            if let tie = left.tie, tie.anchor >= right.source - 1e-9 { left.tie = nil } else { right.tie = nil }
            clips[index] = left
            clips.append(right)
        case 4:   // a split put back
            guard let right = clips.firstIndex(where: { one in clips.contains { meets($0, one) } }),
                  let left = clips.firstIndex(where: { meets($0, clips[right]) }) else { return }
            clips[left].length += clips[right].length
            clips[left].tie = clips[left].tie ?? clips[right].tie
            clips.remove(at: right)
        case 5: clips.remove(at: index)
        case 6:   // some clips cut and pasted: new ids, no ties
            let shift = [0.0, 0.0, 0.5, 4.0, 20.0][dice.roll(5)]
            for one in clips.indices where one == index || dice.roll(3) == 0 {
                (clips[one].id, clips[one].tie) = ("\(id)-\(one)", nil)
                clips[one].start += shift
            }
        case 7:   // tied where it stands: at the moment when it plays there, else by its hit or its start
            let clip = clips[index], there = clip.source + moments[name]! - clip.start
            let anchor = clip.plays(there) ? there : clip.file == "tick" ? max(0.1, clip.source) : clip.source
            clips[index].tie = Tie(moment: name, offset: clip.place(anchor) - moments[name]!, anchor: anchor)
        case 8: clips[index].tie = nil
        case 9:
            guard clips[index].tie == nil else { return }
            clips[index].start += 0.5 * Double(dice.roll(9))
        case 10:   // 0.5 s off its head or its tail (an effect: 0.2 s off its head); its tie stays
            let effect = clips[index].file == "tick", by = effect ? 0.2 : 0.5
            guard effect ? clips[index].source == 0 : clips[index].length >= 1.5 else { return }
            clips[index].length -= by
            if effect || dice.roll(2) == 0 { (clips[index].start, clips[index].source) = (clips[index].start + by, clips[index].source + by) }
        case 11:   // an effect put in again whole, its very tie where its moment is now: how the AI re-times a list
            guard clips[index].file == "tick", let tie = clips[index].tie else { return }
            clips[index] = again(tie, id, placed: 1_000 + next)
        case 12:   // the cut between two parts moved: what one loses the other plays, where it was; their ties stay on them
            guard let right = clips.firstIndex(where: { one in clips.contains { meets($0, one) } }),
                  let left = clips.firstIndex(where: { meets($0, clips[right]) }) else { return }
            let by = dice.roll(2) == 0 ? 0.5 : -0.5
            guard clips[left].length + by >= 0.5, clips[right].length - by >= 0.5 else { return }
            clips[left].length += by
            (clips[right].start, clips[right].source) = (clips[right].start + by, clips[right].source + by)
            clips[right].length -= by
        case 13:   // the list's effects built again: some put in again, some left out, some as they are
            for one in clips.indices.reversed() where clips[one].file == "tick" {
                guard let tie = clips[one].tie else { continue }
                switch dice.roll(4) {
                case 0: clips.remove(at: one)
                case 1: break
                default: clips[one] = again(tie, "\(id)-\(one)", placed: 1_000 * next + one)
                }
            }
        default:   // the page drawn again with other moments: what is tied follows them, unless Linkage is off
            render += 1
            let follows = dice.roll(4) > 0
            for (moment, time) in moments {
                let asked = 0.5 * Double([0, 1, -9, 3, 11, 8][Int(time * 2 + Double(render)) % 6]), shift = time + asked < 5 ? 0 : asked
                moments[moment] = time + shift
                for one in clips.indices where follows && clips[one].tie?.moment == moment && clips[one].plays(clips[one].tie!.anchor) { clips[one].start += shift }
            }
        }
    }

    /// The effect's file put in whole under a new id, with a tie there was, where its moment is now.
    private func again(_ tie: Tie, _ id: String, placed: Int) -> Clip {
        var clip = Self.tick(id, placed: placed, at: 0, tie: nil)
        (clip.tie, clip.start) = (tie, moments[tie.moment]! + tie.offset - tie.anchor)
        return clip
    }

    private func meets(_ a: Clip, _ b: Clip) -> Bool {
        a.placed == b.placed && abs(a.start + a.length - b.start) < 1e-6 && abs(a.source + a.length - b.source) < 1e-6
    }

    func snapshot() -> EditSnapshot {
        let names = moments.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map { ($0.key, $0.value) }
        let ties = clips.compactMap { clip in
            clip.tie.map { SnapshotTie(item: clip.id, kind: "clip", shot: "S", moment: $0.moment, offset: $0.offset, anchor: $0.anchor,
                                       anchorAt: clip.plays($0.anchor) ? clip.place($0.anchor) : nil, start: clip.start, end: clip.start + clip.length) }
        }
        var film = M.timeline([M.shot(page: "r\(render)", movie: "r\(render)", start: 0, end: 900, moments: names)], fx: nil, ties: ties)
        for lane in 1...2 {
            let here = clips.filter { $0.lane == lane }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            film.tracks.append(Fixture.sound(here.map { Fixture.piece($0.id, $0.file, $0.start, $0.start + $0.length, source: $0.source, audioOnly: true) },
                                             lane: "a\(lane)", name: "A\(lane)"))
        }
        return film
    }
}

/// What really happened to the ties of `file`'s clips, as the receipt would name it: "<item> <made, removed, changed, off, gone, followed>
/// <moment>" ("off": it sat on its moment before and doesn't now); and how many of their ties didn't go on as they were, named or not (one
/// deleted that was off its moment already is not).
private func truth(_ before: Film, _ after: Film, of file: String) -> (claims: Set<String>, lost: Int) {
    let was = Dictionary(uniqueKeysWithValues: before.clips.map { ($0.id, $0) }), now = Dictionary(uniqueKeysWithValues: after.clips.map { ($0.id, $0) })
    func same(_ a: Film.Tie, _ b: Film.Tie) -> Bool { a.moment == b.moment && abs(a.offset - b.offset) < 1e-6 && abs(a.anchor - b.anchor) < 1e-6 }
    /// Who plays a clip's tied second now: itself, else another part of what was placed (nobody for a second it didn't play itself).
    func holder(_ clip: Film.Clip) -> Film.Clip? {
        if let there = now[clip.id], there.plays(clip.tie!.anchor) || there.tie.map({ same($0, clip.tie!) }) == true { return there }
        guard clip.plays(clip.tie!.anchor) else { return nil }
        return after.clips.first { $0.placed == clip.placed && $0.plays(clip.tie!.anchor) }
    }
    func off(_ clip: Film.Clip, _ tie: Film.Tie, in film: Film) -> Bool { abs(clip.place(tie.anchor) - film.moments[tie.moment]! - tie.offset) > 1.0 / 60 }
    var claims: Set<String> = [], goesOn: Set<String> = [], kept = 0
    let tied = before.clips.filter { $0.file == file && $0.tie != nil }
    for clip in after.clips where clip.file == file {
        guard let tie = clip.tie else { continue }
        let held = tied.filter { holder($0)?.id == clip.id }
        let itself = was[clip.id].flatMap { $0.tie != nil && holder($0) == nil ? $0 : nil }
        guard let origin = held.first(where: { same($0.tie!, tie) }) ?? held.first(where: { $0.id == clip.id }) ?? itself ?? held.first else {
            // A new part tied by a second trimmed out of it since holds nothing of it: no tie was made.
            let wasThere = was[clip.id] != nil
                || clip.plays(tie.anchor) && before.clips.contains { $0.placed == clip.placed && $0.plays(tie.anchor) }
            if wasThere { claims.insert("\(clip.id) made \(tie.moment)") }
            continue
        }
        goesOn.insert(origin.id)
        guard same(origin.tie!, tie) else {
            claims.insert("\(clip.id) changed \(tie.moment)")
            continue
        }
        kept += 1
        let shift = clip.place(tie.anchor) - origin.place(tie.anchor)
        if abs(shift) > 1e-6, origin.plays(tie.anchor), clip.plays(tie.anchor), !off(origin, tie, in: before), !off(clip, tie, in: after) {
            claims.insert("\(clip.id) followed \(tie.moment)")
        }
    }
    for clip in tied where !goesOn.contains(clip.id) {
        let tie = clip.tie!, holder = holder(clip), sat = clip.plays(tie.anchor) && !off(clip, tie, in: before)
        guard let there = holder ?? now[clip.id] else {
            if sat { claims.insert("\(clip.id) gone \(tie.moment)") }
            continue
        }
        if there.tie?.moment != tie.moment { claims.insert("\(there.id) removed \(tie.moment)") }
        if sat, there.tie == nil, holder == nil || off(there, tie, in: after) { claims.insert("\(there.id) off \(tie.moment)") }
    }
    return (claims, tied.count - kept)
}

/// What the receipt gets wrong about a round, if anything.
private func problems(_ receipt: EditReceipt, _ before: Film, _ after: Film) -> [String] {
    let moments = receipt.moments ?? ReceiptMoments()
    let claims = moments.ties.map { "\($0.item) \($0.change.rawValue) \($0.moment)" }
        + moments.nearMoment.map { "\($0.item) \($0.gone == true ? "gone" : "off") \($0.moment)" }
        + moments.followed.map { "\($0.item) followed \($0.moment)" }
    let files = Dictionary((before.clips + after.clips).map { ($0.id, $0.file) }, uniquingKeysWith: { first, _ in first })
    func of(_ file: String) -> Set<String> { Set(claims.filter { files[String($0.prefix { $0 != " " })] == file }) }
    /// The ties before the round a set of claims says didn't go on.
    func lost(_ claims: Set<String>) -> Int {
        Set(claims.compactMap { claim -> String? in
            let words = claim.split(separator: " ")
            return ["made", "followed"].contains(words[1]) ? nil : ["removed", "off"].contains(words[1]) ? "\(words[0]) \(words[2])" : claim
        }).count
    }
    var found: [String] = []
    let voice = truth(before, after, of: "voice").claims, ticks = truth(before, after, of: "tick")
    if of("voice") != voice { found.append("the narration: \(of("voice").sorted()), truly \(voice.sorted())") }
    // The very ties that went with their clips and came back on new ones were not lost.
    let was = Dictionary(uniqueKeysWithValues: before.clips.map { ($0.id, $0) }), now = Dictionary(uniqueKeysWithValues: after.clips.map { ($0.id, $0) })
    func held(_ film: Film, notIn other: [String: Film.Clip]) -> [String: Int] {
        Dictionary(film.clips.filter { $0.file == "tick" && other[$0.id] == nil }.compactMap { clip -> (String, Int)? in
            clip.tie.flatMap { clip.plays($0.anchor) ? (String(format: "%@ %.3f %.3f", $0.moment, $0.offset, $0.anchor), 1) : nil }
        }, uniquingKeysWith: +)
    }
    let wentAway = held(before, notIn: now), cameBack = held(after, notIn: was)
    let back = wentAway.reduce(0) { $0 + min($1.value, cameBack[$1.key] ?? 0) }, most = before.clips.filter { $0.file == "tick" && $0.tie != nil }.count - back
    if lost(of("tick")) > most { found.append("a tie that came back counted as lost: \(of("tick").sorted()), at most \(most)") }
    if lost(of("tick")) > ticks.lost { found.append("more effects' ties lost than were: \(of("tick").sorted()), truly \(ticks.lost), \(ticks.claims.sorted())") }
    for (effect, said) in Dictionary(grouping: of("tick"), by: { String($0.prefix { $0 != " " }) }) where lost(Set(said)) > 1 {
        found.append("\(effect) stands for more than one: \(said.sorted())")
    }
    if Set(claims).count != claims.count { found.append("said twice: \(claims.sorted())") }
    /// Whether a clip sits on a moment by every tie to it that there was and it may have taken over (at their own distances).
    func sits(_ clip: Film.Clip, on moment: String) -> Bool {
        let ties = before.clips.filter { $0.file == clip.file }.compactMap(\.tie).filter { $0.moment == moment && clip.plays($0.anchor) }
        return !ties.isEmpty && ties.allSatisfy { abs(clip.place($0.anchor) - after.moments[moment]! - $0.offset) <= 1.0 / 60 }
    }
    for claim in claims {
        let words = claim.split(separator: " ").map(String.init)
        let holds = switch words[1] {
        case "made", "changed", "followed": now[words[0]]?.tie?.moment == words[2]
        case "removed": now[words[0]] != nil && now[words[0]]?.tie?.moment != words[2]
        case "off": now[words[0]].map { $0.tie == nil && !sits($0, on: words[2]) } == true
        default: now[words[0]] == nil && was[words[0]]?.tie?.moment == words[2]
        }
        if !holds { found.append("not so after the round: \(claim)") }
    }
    return found + amounts(moments, before, after) + offTheirMoment(moments, before, after) + runs(receipt, before, after)
}

/// The moments that moved, from where to where, and by how much what followed moved.
private func amounts(_ said: ReceiptMoments, _ before: Film, _ after: Film) -> [String] {
    let shifts = Dictionary(uniqueKeysWithValues: after.moments.map { ($0.key, $0.value - before.moments[$0.key]!) })
    let moved = said.moved.map { String(format: "%@ %.3f %.3f", $0.moment, $0.from, $0.to) }.sorted()
    let truly = shifts.filter { abs($0.value) > 1.0 / 60 }.map { String(format: "%@ %.3f %.3f", $0.key, before.moments[$0.key]!, after.moments[$0.key]!) }.sorted()
    return (moved == truly ? [] : ["moments moved \(moved), truly \(truly)"])
        + said.followed.filter { abs($0.shift - shifts[$0.moment]!) > 1e-6 }.map { "\($0.item) followed by \($0.shift), its moment moved \(shifts[$0.moment]!)" }
}

/// Every tied clip off its moment, by how much; not one that was off it by as much before (a new clip with a gone one's very tie may be it).
private func offTheirMoment(_ said: ReceiptMoments, _ before: Film, _ after: Film) -> [String] {
    func off(_ clip: Film.Clip, in film: Film) -> Double? { clip.tie.flatMap { clip.plays($0.anchor) ? clip.place($0.anchor) - film.moments[$0.moment]! - $0.offset : nil } }
    func same(_ a: Film.Tie?, _ b: Film.Tie?) -> Bool {
        guard let a, let b else { return false }
        return a.moment == b.moment && abs(a.offset - b.offset) < 1e-6 && abs(a.anchor - b.anchor) < 1e-6
    }
    var found: [String] = []
    let told = Dictionary(said.offMoment.map { ("\($0.item) \($0.moment)", $0.offBy) }, uniquingKeysWith: { first, _ in first })
    for clip in after.clips {
        guard let tie = clip.tie, let by = off(clip, in: after), abs(by) > 1.0 / 60 else { continue }
        let already = before.clips.filter { $0.file == clip.file && same($0.tie, tie) && off($0, in: before).map { abs($0 - by) <= 1.0 / 60 && abs($0) > 1.0 / 60 } == true }
        let itself = already.contains { $0.id == clip.id }, maybe = itself || already.contains { one in !after.clips.contains { $0.id == one.id && $0.plays(tie.anchor) } }
        let claim = told["\(clip.id) \(tie.moment)"]
        if let claim, itself || abs(claim - by) > 1e-6 { found.append("\(clip.id) said off \(tie.moment) by \(claim), truly \(itself ? "as before" : "\(by)")") }
        if claim == nil, !maybe { found.append("\(clip.id) is off \(tie.moment) by \(by), not said") }
    }
    for item in said.offMoment where after.clips.first(where: { $0.id == item.item && $0.tie?.moment == item.moment }).flatMap({ off($0, in: after) }).map({ abs($0) > 1.0 / 60 }) != true {
        found.append("\(item.item) said off \(item.moment), and isn't")
    }
    return found
}

/// What the receipt says of the tracks against what followed: a clip that followed as it was is in no move and no change; and when nothing
/// but the page changed, with every clip in its place or gone with its moment, nothing is said at all.
private func runs(_ receipt: EditReceipt, _ before: Film, _ after: Film) -> [String] {
    let was = Dictionary(uniqueKeysWithValues: before.clips.map { ($0.id, $0) })
    let followed = Set((receipt.moments?.followed ?? []).map(\.item)), tracks: Set<String> = ["A1", "A2"]
    func asItWas(_ clip: Film.Clip) -> Bool { was[clip.id].map { abs($0.source - clip.source) < 1e-6 && abs($0.length - clip.length) < 1e-6 } == true }
    // A narration's parts may share a run: only whole clips are told apart here.
    let whole = Set(after.clips.filter { followed.contains($0.id) && asItWas($0) && $0.file == "tick" }.map(\.id))
    var found = receipt.moves.filter { whole.contains($0.clip) }.map { "\($0.clip) followed its moment and is said to have moved \($0.shift)" }
        + receipt.changes.filter { whole.contains($0.clip) }.map { "\($0.clip) followed its moment and is said \($0.kind.rawValue)" }
    let parts = before.clips.filter { $0.file == "voice" }.count   // one that followed leaves the run it shared: a change of runs
    let still = before.clips.count == after.clips.count && after.clips.allSatisfy { clip in
        asItWas(clip) && (abs(was[clip.id]!.start - clip.start) < 1e-6 || followed.contains(clip.id) && (clip.file == "tick" || parts == 1))
    }
    let said = receipt.moves.filter { tracks.contains($0.track) }.map { "\($0.track) moved \($0.shift)" }
        + receipt.changes.filter { tracks.contains($0.track) }.map { "\($0.clip) \($0.kind.rawValue)" }
    if still, !said.isEmpty { found.append("nothing but the page and what followed it changed: \(said)") }
    return found
}
