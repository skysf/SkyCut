import Foundation
import SrtFlowCore

// 一条上层视频轨或音频轨（`EditLane`）。2026-10-16 从 VideoEditModels.swift 拆出来（那个文件只许降不许涨）。
//
// 管什么：轨的身份、段、整轨隐藏、颜色号、轨道头推子，以及它怎么存盘（缺键的默认值）；putting a clip into the first lane with
// room (`place`, moved here from VideoEditModels.swift on 2026-11-19, which may only shrink); looking through clips where they lie (`ClipScan`).
// 不管什么：主轨（`TimelineState.mainClips`，主轨不是 EditLane）、轨道的删除和颜色补号（TimelineState）。

/// 一条上层视频轨或音频轨：有身份（行的增删不串号）、可整轨隐藏、有自己的颜色。
struct EditLane: Identifiable, Hashable, Sendable {
    let id: UUID
    var clips: [EditClip]
    /// 隐藏的轨：灰显不可编辑，预览和导出都当它不存在。
    var isHidden: Bool
    /// 这条轨在时间线上的颜色号（见 TrackPalette）。
    ///
    /// nil = 还没补号：新 append 出来的轨、以及 2026-09-17 之前存的老工程。
    /// `assignMissingTrackColors()` 会在读盘和每次状态提交后补上，补过就不再动
    /// —— 颜色必须绑轨道身份，绑行号的话删掉中间一条轨会让下面所有轨换色。
    var colorIndex: Int?
    /// 轨道头推子：整条轨的音量（线性幅度 0…2，1 = 0 dB），乘在每段自己的
    /// 音量 / 曲线之上。见 docs/architecture/audio-mixer.md。
    var volume: Double

    init(
        id: UUID = UUID(), clips: [EditClip] = [], isHidden: Bool = false,
        colorIndex: Int? = nil, volume: Double = 1
    ) {
        self.id = id
        self.clips = clips
        self.isHidden = isHidden
        self.colorIndex = colorIndex
        self.volume = volume
    }

    /// Puts a clip into the first lane that is not hidden and has room for it (kept in time order), or a new lane when none has.
    /// Returns the lane's index (`TimelineState.place`).
    static func place(_ clip: EditClip, in lanes: inout [EditLane]) -> Int {
        for index in lanes.indices where !lanes[index].isHidden && fits(clip, in: lanes[index].clips) {
            lanes[index].clips.append(clip)
            lanes[index].clips.sort { $0.timelineStart < $1.timelineStart }
            return index
        }
        lanes.append(EditLane(clips: [clip]))
        return lanes.count - 1
    }

    private static func fits(_ clip: EditClip, in track: [EditClip]) -> Bool {
        !track.contains { $0.timelineStart < clip.timelineEnd - 0.001 && clip.timelineStart < $0.timelineEnd - 0.001 }
    }
}

/// Looks through clips where they lie in their array, without copying one. `for clip in clips` and `clips.first { … }` copy every clip they
/// pass, and a clip holds some forty references: finding one of 200 by its id took 190 µs in a debug build, this way 4, and a small edit and its
/// receipt ask hundreds of times (docs/bugfixes/2026-12-19-code-shots-slowed-every-round.md). For questions about a field or two of each; whoever
/// keeps a clip copies that one.
enum ClipScan {
    /// For the checks: the work done on the main thread while they count it (nil: not counted), so what a change costs is pinned as work, not
    /// as time.
    struct Work {
        /// Lanes looked through where they lie.
        var looks = 0
        /// Lists of all clips made, every clip copied (`allClips`, `laneClips`).
        var lists = 0
    }

    nonisolated(unsafe) static var workForChecks: Work?

    static func noteList() { if workForChecks != nil, Thread.isMainThread { workForChecks?.lists += 1 } }

    /// The first clip `matches` says yes to. The pointer is good for that call only.
    static func firstIndex(in clips: [EditClip], where matches: (UnsafePointer<EditClip>) -> Bool) -> Int? {
        if workForChecks != nil, Thread.isMainThread { workForChecks?.looks += 1 }
        return clips.withUnsafeBufferPointer { buffer in
            guard let first = buffer.baseAddress else { return nil }
            var clip = first
            let end = first + buffer.count
            while clip < end {
                if matches(clip) { return clip - first }
                clip += 1
            }
            return nil
        }
    }

    static func index(of id: UUID, in clips: [EditClip]) -> Int? { firstIndex(in: clips) { $0.pointee.id == id } }

    static func each(in clips: [EditClip], _ look: (UnsafePointer<EditClip>) -> Void) {
        _ = firstIndex(in: clips) { look($0); return false }
    }

    /// Every clip of a timeline in `allClips`' order: V1, the upper lanes, the sound lanes.
    static func each(in state: TimelineState, _ look: (UnsafePointer<EditClip>) -> Void) {
        each(in: state.mainClips, look)
        eachOffMain(in: state, look)
    }

    /// The same without V1: `laneClips`' order.
    static func eachOffMain(in state: TimelineState, _ look: (UnsafePointer<EditClip>) -> Void) {
        for lane in state.overlayTracks { each(in: lane.clips, look) }
        for lane in state.audioTracks { each(in: lane.clips, look) }
    }

    static func contains(in state: TimelineState, where matches: (UnsafePointer<EditClip>) -> Bool) -> Bool {
        firstIndex(in: state.mainClips, where: matches) != nil
            || state.overlayTracks.contains { firstIndex(in: $0.clips, where: matches) != nil }
            || state.audioTracks.contains { firstIndex(in: $0.clips, where: matches) != nil }
    }

    /// The clips with these ids, each once (the first of `allClips`).
    static func clips(_ ids: Set<UUID>, in state: TimelineState) -> [UUID: EditClip] {
        var found: [UUID: EditClip] = [:]
        guard !ids.isEmpty else { return found }
        each(in: state) { clip in
            let id = clip.pointee.id
            if ids.contains(id), found[id] == nil { found[id] = clip.pointee }
        }
        return found
    }
}

extension EditLane: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, clips, isHidden, colorIndex, volume
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            clips: try c.decodeIfPresent([EditClip].self, forKey: .clips) ?? [],
            isHidden: try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false,
            colorIndex: try c.decodeIfPresent(Int.self, forKey: .colorIndex),
            // v19 起才有。缺键 = 推子在 0 dB，就是老版本的声音。
            volume: AudioGain.clampedLinear(try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1)
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(clips, forKey: .clips)
        try c.encode(isHidden, forKey: .isHidden)
        try c.encodeIfPresent(colorIndex, forKey: .colorIndex)
        // 推子没动过（0 dB）不写键，与 `requiresFormatVersion19` 同源。
        if volume != 1 { try c.encode(volume, forKey: .volume) }
    }
}
