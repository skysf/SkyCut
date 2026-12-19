import Foundation

// MARK: - How a one-step change settles before it lands: the magnet, linkage, shapes across a canvas change, track colors
//
// What it covers: the transaction `VideoEditProject.perform` runs on every one-step change, in its one order: the magnet packs
// V1 only when V1's arrangement changed (`MainMagnet`); then the ties to code shots' moments are kept up, whatever the Linkage switch
// (`TimelineMomentFollow.keepUp`: a split re-points them, a remap drops them; code-shots plan 6.4 step 2); then linkage moves or
// deletes what sits on a picture that moved, and moves what is tied to a moment that moved (rule 14) (after
// the magnet: it counts the packed places; docs/architecture/timeline-linkage.md); then a canvas change keeps each clip's,
// text's and shape's shape (`CanvasReframe`, after linkage: internal geometry must not look like a user's edit and suppress a
// linked move); last, tracks without a color get one. The edit receipt's fixes run the very same transaction on a copy before
// anything is applied (EditFixDryRun), so what is checked is what would land.
// Continuous edits settle with `settleLive` (liveApply): the magnet, the ties' bookkeeping and linkage, no reframe, never a delete.
// What it doesn't: the undo step, the preview, the editing-style stamp (perform).

enum TimelineSettlement {
    /// Settles `next`, the change made on top of `before`. `linkage`: the project's Linkage switch; `deletesContent`: the change
    /// really deletes (⌫, delete_items, cut_speech), so what sits on a deleted picture goes too.
    @discardableResult
    static func settle(_ next: inout TimelineState, after before: TimelineState, linkage: Bool,
                       deletesContent: Bool) -> TimelineLinkage.Report {
        // 磁吸：只在改到了 V1 的排布（或者磁吸这次才打开）时排紧 V1 —— 改字幕、音量、别的轨永远不动 V1（`MainMagnet`）。
        let packed = MainMagnet.settle(&next, after: before)
        // Ties to code shots' moments kept up with the change, whatever the switch (a tie the bookkeeping changed is not a touch). `tied`:
        // whether anything is, asked once for the whole settlement.
        let tied = TimelineMomentFollow.keepUp(&next, after: before)
        let before = TimelineMomentFollow.aligningTies(before, with: next, tied: tied)
        // 联动：主轨的画面挪了，压在上面、这次没被碰过的东西跟着挪 / 删 —— 磁吸合拢之后、补色之前。
        var report = linkage
            ? TimelineLinkage.follow(from: before, to: &next, deletesContent: deletesContent, tied: tied) : TimelineLinkage.Report()
        report.magnetPacked = packed
        // Reframe after linkage: internal geometry changes must not look like user edits and suppress linked moves or deletions.
        CanvasReframe.keepShapes(&next, after: before)
        next.assignMissingTrackColors()
        return report
    }

    /// A continuous edit's step (drag, trim, slider), replayed from its snapshot each time: the magnet, the ties' bookkeeping, then
    /// linkage when the switch is on (never a real delete).
    static func settleLive(_ next: inout TimelineState, after snapshot: TimelineState, linkage: Bool) {
        MainMagnet.settle(&next, after: snapshot)
        let tied = TimelineMomentFollow.keepUp(&next, after: snapshot)
        let snapshot = TimelineMomentFollow.aligningTies(snapshot, with: next, tied: tied)
        // 联动（同 `settle`）：裁主轨块的头尾、拖转场把手时，压在上面的东西实时跟着画面走；连续编辑不传真删（说的话被裁掉的字幕照样删：每拍从快照重放，拖回来就回来）。
        if linkage { TimelineLinkage.follow(from: snapshot, to: &next, deletesContent: false, tied: tied) }
        next.assignMissingTrackColors()
    }
}
