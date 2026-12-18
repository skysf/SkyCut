import Foundation

// MARK: - V1 packed end to end: where each clip starts, and how much a transition overlaps
//
// What it covers: the one formula for the magnet's packing (`TimelineState.packMain`) and for the insertion line a drag of V1 shows
// (`TimelineSnap.mainInsertion`), and the overlap a transition takes between two V1 clips. Moved out of VideoEditModels.swift unchanged
// (2026-12-19), to make room there for code shots' ties. What it doesn't: the overlap a render copy settles
// (`TimelineState.transitionOverlap(afterMainIndex:)`, `TransitionDurationLimit`), when V1 is packed (`MainMagnet`).

enum MainTrackPacking {
    /// 这组块首尾相接（转场按 xfade 的收紧规则叠掉）后各自的起点。
    ///
    /// **磁吸排列和拖动中的主轨插入指示线共用这一份**。指示线必须在「插入之后的
    /// 最终数组」上调它 —— 插进来的短块会改变相邻关系，能叠掉的量跟着变
    /// （45% 是按**两边**任一段收紧的），拿插入前的数组算出来的缝会说谎。
    static func starts(_ clips: [EditClip]) -> [Double] {
        var starts: [Double] = []
        starts.reserveCapacity(clips.count)
        var cursor = 0.0
        for index in clips.indices {
            starts.append(cursor)
            cursor += clips[index].timelineDuration - overlap(in: clips, afterIndex: index)
        }
        return starts
    }

    /// 对任意一组「排成主轨」的块算一处转场叠掉多少 —— 拖动中的插入位置预览
    /// （`TimelineSnap.mainInsertion`）要在**去掉被拖块**的数组上重算一遍游标。
    /// 公式只有这一份：预览和 `packMain` 用同一个，才不会指示线在这、落点在那。
    static func overlap(in clips: [EditClip], afterIndex index: Int) -> Double {
        guard index >= 0, index + 1 < clips.count else { return 0 }
        let clip = clips[index]
        guard clip.transitionAfter != .none else { return 0 }
        return min(
            clip.transitionDuration,
            clip.timelineDuration * 0.45,
            clips[index + 1].timelineDuration * 0.45
        )
    }
}
