import Foundation

// MARK: - Who holds after a round what an item held before it (code-shots plan section 9)
//
// What it covers: both sides' items (EditMomentItems), and for one of an item's own seconds (the one tied to a moment) who holds it on
// the other side: the item itself, else, for a clip, a clip of the same media that took it this round: a split's other piece, the whole
// its undo put back, the clip it was pasted as. So material that was cut, pasted or put back is neither gone nor new; a clip of the same
// file that held that second all along is another playback, never it. And how far an item moved whole, its both ends by as much.
// What it doesn't: ties (EditMomentTies; also a subtitle line's halves, which only their tie tells apart from two lines), moments.
// Cost: looked up by id; clips of the same media only for an item the other side doesn't have, or that lost the second.

struct EditMomentLineage: Equatable, Sendable {
    let before: EditMomentItems
    let after: EditMomentItems
    private let epsilon: Double

    init(before: EditSnapshot, after: EditSnapshot, epsilon: Double) {
        (self.before, self.after, self.epsilon) = (EditMomentItems(before), EditMomentItems(after), epsilon)
    }

    /// Who holds a before item's own second after the round; nil: nothing does.
    func holder(of item: String, second: Double) -> String? { find(item, second, from: before, to: after) }
    /// Who held an after item's own second before the round; nil: nothing did.
    func origin(of item: String, second: Double) -> String? { find(item, second, from: after, to: before) }

    private func find(_ id: String, _ second: Double, from: EditMomentItems, to: EditMomentItems) -> String? {
        if to[id]?.time(of: second, epsilon: epsilon) != nil { return id }
        guard let item = from[id], let asset = item.asset else { return nil }
        let at = item.place(of: second)
        var nearest: (id: String, away: Double)?
        for other in to.clips[asset] ?? [] where other != id {
            guard let there = to[other]?.time(of: second, epsilon: epsilon), from[other]?.time(of: second, epsilon: epsilon) == nil,
                  abs(there - at) < nearest?.away ?? .infinity else { continue }
            nearest = (other, abs(there - at))
        }
        return nearest?.id
    }

    /// How far an after item moved whole since the before item it comes from: both its ends by as much, a clip's measured where its media
    /// was (nil: it didn't move whole, or they aren't one).
    func displacement(of item: String, since origin: String) -> Double? {
        guard let now = after[item], let was = before[origin], now.kind == was.kind, now.asset == was.asset else { return nil }
        var (head, tail) = (was.start, was.end)
        if now.asset != nil {
            (head, tail) = (was.place(of: now.sourceStart), was.place(of: now.sourceStart + (now.end - now.start) * now.speed))
        }
        let shift = now.start - head
        return abs((now.end - tail) - shift) <= epsilon ? shift : nil
    }
}
