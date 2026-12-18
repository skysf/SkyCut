import Foundation

// MARK: - What follows a code shot's moment: the rules, on plain values
//
// What it covers (docs/plans/2026-12-18-code-shots.md, sections 6.2–6.4 and 10): where a tied item's anchor sits on the timeline;
// whether a change keeps a tie (upkeep: a change that moved the item off its moment remaps it, so the tie goes; one that left it on
// its moment, or didn't move it, keeps it, also while the item is off its moment); "on a moment"; and the follow plan of linkage
// rule 14 — each tied item moves by its moment's shift (the moment's time after the change minus before), keeping its offset; a move
// that would put an item before 0:00, or a voice over another heard voice once every move is made, isn't made: the item stays, and
// says why. Nothing is trimmed.
// What it doesn't: the stored tie (`MomentTie`), which items can be tied and the timeline itself (the App's `TimelineMomentFollow`),
// where moments fall in a shot's pieces (the linkage's piece mapping). Fed plain values; Foundation only, no I/O.
// Why here and not in SrtFlowShared (the plan's section 10 put it there): linkage rule 14 runs inside `TimelineLinkage.follow`, which
// 22 checks compile with SrtFlowCore alone; the rules sit beside the stored tie instead, one copy, still Foundation-only.

public enum MomentTies {
    /// A tie's target: one moment of one shot (a clip id).
    public struct Key: Hashable, Sendable {
        public var shot: UUID
        public var moment: String

        public init(shot: UUID, moment: String) {
            self.shot = shot
            self.moment = moment
        }
    }

    /// Where an anchor sits on the timeline: a clip's source second through its start, source start and speed; any other item's
    /// seconds from its start.
    public static func anchorTime(clipStart: Double, sourceStart: Double, speed: Double, anchor: Double) -> Double {
        clipStart + (anchor - sourceStart) / max(0.05, speed)
    }

    /// The anchor sits at the moment plus the offset, within `epsilon` (half a frame for "on its moment" in reports).
    public static func onMoment(anchorTime: Double, momentTime: Double, offset: Double, epsilon: Double) -> Bool {
        abs(anchorTime - (momentTime + offset)) <= epsilon
    }

    /// Upkeep of one tie through one change (plan 6.4 step 2). `anchorBefore` / `anchorAfter`: the anchor's timeline time before and
    /// after the change (nil after: the anchor left the item); `momentAfter`: the moment's time after it (nil: gone, or unknown).
    /// A change that moved the anchor keeps the tie only when it left it on its moment (the shot moved with it); a change that didn't
    /// move it keeps it, wherever it is.
    public static func keeps(anchorBefore: Double, anchorAfter: Double?, momentAfter: Double?, offset: Double, epsilon: Double) -> Bool {
        guard let anchorAfter else { return false }
        guard abs(anchorAfter - anchorBefore) > epsilon else { return true }
        guard let momentAfter else { return false }
        return onMoment(anchorTime: anchorAfter, momentTime: momentAfter, offset: offset, epsilon: epsilon)
    }

    /// A tied item as rule 14 sees it.
    public struct Item: Sendable {
        public var id: UUID
        public var key: Key
        /// Its span on the timeline now.
        public var start: Double
        public var end: Double
        /// A heard voice: voice never lands over voice.
        public var voice: Bool

        public init(id: UUID, key: Key, start: Double, end: Double, voice: Bool) {
            self.id = id
            self.key = key
            self.start = start
            self.end = end
            self.voice = voice
        }
    }

    public enum Why: String, Sendable {
        /// The move would put it before 0:00.
        case beforeStart = "before_start"
        /// It is a voice, and it would land over another heard voice.
        case voiceOverVoice = "voice_over_voice"
        /// Its moment isn't known (a movie rendered before moments) or is gone.
        case momentUnknown = "moment_unknown"
    }

    public struct Plan: Equatable, Sendable {
        /// Item → how far it moves.
        public var moves: [UUID: Double] = [:]
        /// Items whose moment moved but which stay, and why.
        public var stays: [UUID: Why] = [:]

        public init() {}
    }

    /// Rule 14's plan. `before` / `after`: each moment's timeline time before and after the change (a moment missing on either side
    /// is unknown); `voices`: the spans of every other heard voice, where they will be. `epsilon`: a shift smaller than this is none.
    public static func plan(_ items: [Item], before: [Key: Double], after: [Key: Double], voices: [(start: Double, end: Double)],
                            epsilon: Double) -> Plan {
        var plan = Plan()
        for item in items {
            guard let was = before[item.key], let now = after[item.key] else {
                if before[item.key] != nil || after[item.key] != nil { plan.stays[item.id] = .momentUnknown }
                continue
            }
            let shift = now - was
            guard abs(shift) > epsilon else { continue }
            guard item.start + shift >= -epsilon else {
                plan.stays[item.id] = .beforeStart
                continue
            }
            plan.moves[item.id] = shift
        }
        // Voice over voice, once every move is made: a moved voice that would overlap another heard voice (moved or not) stays. A voice
        // that stays takes its place back, so the check runs again until nothing more stays (Codex CXSHOTS4 C7: three voices in a row,
        // the first two moving on, left the first over the second).
        let voiced = items.filter(\.voice)
        var settled = false
        while !settled {
            settled = true
            let landed = voiced.map { item in (id: item.id, start: item.start + (plan.moves[item.id] ?? 0), end: item.end + (plan.moves[item.id] ?? 0)) }
            for (index, here) in landed.enumerated() where plan.moves[here.id] != nil {
                let others = landed.enumerated().filter { $0.offset != index }.map { ($0.element.start, $0.element.end) } + voices
                guard others.contains(where: { here.start < $0.1 - epsilon && $0.0 < here.end - epsilon }) else { continue }
                plan.moves[here.id] = nil
                plan.stays[here.id] = .voiceOverVoice
                settled = false
                break
            }
        }
        return plan
    }
}
