import Foundation

// MARK: - What the receipt compares code shots' moments and ties with, made once per diff (code-shots plan section 9)
//
// What it covers: which moment is which (EditMomentGroups), who holds after the round what an item held before it (EditMomentLineage)
// and each tie's earlier self (EditMomentTies): the diff needs them for the moves they explain (EditMoments.followed), the section for
// everything else. nil for two sides without a code shot or a tie: nothing is made then.
// What it doesn't: the comparisons themselves.

struct EditMomentContext: Equatable, Sendable {
    let groups: EditMomentGroups
    let lineage: EditMomentLineage
    let ties: EditMomentTies

    init?(before: EditSnapshot, after: EditSnapshot, epsilon: Double) {
        guard !(before.shots.isEmpty && after.shots.isEmpty && before.ties.isEmpty && after.ties.isEmpty) else { return nil }
        groups = EditMomentGroups(before: before.shots, after: after.shots, epsilon: epsilon)
        lineage = EditMomentLineage(before: before, after: after, groups: groups, half: EditMoments.halfFrame(after), epsilon: epsilon)
        ties = EditMomentTies(before: before, after: after, lineage: lineage, groups: groups, epsilon: epsilon)
    }
}
