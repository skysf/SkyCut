import AppKit
import SwiftUI
import SrtFlowCore
@testable import SrtFlow

// The code-shots pictures' timeline (scripts/render-code-shots.sh): a code shot on V2 with three moments and a part seam, a
// picture on V1, a narration on A1 and an impact on A2 tied to "shatter" (on it), a thud on A2 tied to "settle" (off it, as
// with the Linkage switch off: still tied, not followed), and a title tied to "shatter". The production blocks (ClipBlockView, TextBlockView) in lanes
// like the timeline's, fed the sample marks; a hover picture adds the tooltip bubble the strip would show (the real one is a
// panel of its own, which a window capture can't hold). Only images, no verdicts.

@MainActor
enum CodeShotsScene {
    static let shotStart = 1.0
    /// The shot's moments, seconds into its 5.875 s page (the last one inside the render but trimmed out of the 5.4 s piece, so
    /// its block draws three), and where its kept earlier part meets the redrawn one.
    static let marks = CodeShotMarks(moments: [.init(name: "crack", time: 1.1), .init(name: "shatter", time: 2.4),
                                                .init(name: "settle", time: 4.6), .init(name: "after_the_long_shatter_echo", time: 5.6)],
                                      seams: [3.0])

    struct Clips {
        var picture: EditClip
        var shot: EditClip
        var narration: EditClip
        var impact: EditClip
        var thud: EditClip
        var title: TextOverlay
    }

    /// The scene's timeline, with media files of placeholder bytes (no picture, no waveform: only the blocks' looks).
    static func state(media: URL) throws -> (TimelineState, Clips) {
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        func file(_ name: String) throws -> URL {
            let url = media.appendingPathComponent(name)
            try Data("placeholder".utf8).write(to: url)
            return url
        }
        let page = "<!doctype html><html><body><canvas></canvas><script>window.motion = {duration: 5.875};</script></body></html>"
        var shot = EditClip(sourceURL: try file("motion-glass.mov"), sourceDuration: 5.4, timelineStart: shotStart)
        shot.webMotion = WebMotionClipRecord(
            page: page, parametersJSON: ##"{"glass":"#d9a441","title":"The glass"}"##, name: "01s · glass",
            // The page's own labels, shown as the page wrote them (as any page's are), in every language.
            parameterFields: [.init(key: "glass", label: "Glass colour", kind: .color), .init(key: "title", label: "Title")],
            duration: 5.875, width: 1920, height: 1080, fps: 24)
        let clips = Clips(
            picture: EditClip(sourceURL: try file("Kitchen window.mov"), sourceDuration: 8, timelineStart: 0),
            shot: shot,
            narration: EditClip(sourceURL: try file("Narration 04.m4a"), isAudioOnly: true, sourceDuration: 3.6, timelineStart: 2.9),
            impact: EditClip(sourceURL: try file("Glass impact.wav"), isAudioOnly: true, sourceDuration: 0.8, timelineStart: 3.3),
            thud: EditClip(sourceURL: try file("Settle thud.wav"), isAudioOnly: true, sourceDuration: 0.6, timelineStart: 6.0),
            title: TextOverlay(text: "THE GLASS", timelineStart: 3.4, duration: 2.0, row: 0))
        var state = TimelineState()
        state.mainClips = [clips.picture]
        state.overlayTracks = [EditLane(clips: [clips.shot])]
        state.audioTracks = [EditLane(clips: [clips.narration]), EditLane(clips: [clips.impact, clips.thud])]
        state.textOverlays = [clips.title]
        state.assignMissingTrackColors()
        return (state, clips)
    }

    /// The lanes at `pps` points a second; `hover` adds the bubble a tick ("moment") or a follower's head ("follower") shows.
    static func view(_ clips: Clips, project: VideoEditProject, pps: Double, hover: String? = nil) -> some View {
        let shatter = shotStart + 2.4
        let lanes = VStack(alignment: .leading, spacing: 4) {
            lane("T", height: 26, width: 8 * pps) {
                TextBlockView(overlay: clips.title, pps: pps, isSelected: false, drag: drag, isDragMember: false, onSelect: { _ in },
                              onEdit: {}, onDragBegin: {}, onDragChange: { _, _ in }, onDragEnd: {}, canTrim: true, onTrim: { _, _ in },
                              onTrimEnd: {}, onToggleHidden: {}, onClipboard: { _ in }, project: project, onMarkerPeek: { _ in },
                              tieMark: MomentTieMark(moment: "shatter", offset: 0))
                    .equatable()
            }
            lane("V2", height: 56, width: 8 * pps) {
                block(clips.shot, .overlay(0), height: 56, pps: pps, project: project, shotMarks: marks)
            }
            lane("V1", height: 56, width: 8 * pps) { block(clips.picture, .main, height: 56, pps: pps, project: project) }
            lane("A1", height: 44, width: 8 * pps) {
                block(clips.narration, .audio(0), height: 44, pps: pps, project: project,
                      tie: MomentTieMark(moment: "shatter", offset: shatter - clips.narration.timelineStart))
            }
            lane("A2", height: 44, width: 8 * pps) {
                block(clips.impact, .audio(1), height: 44, pps: pps, project: project,
                      tie: MomentTieMark(moment: "shatter", offset: shatter - clips.impact.timelineStart))
                block(clips.thud, .audio(1), height: 44, pps: pps, project: project, tie: MomentTieMark(moment: "settle", offset: 0.1))
            }
        }
        return lanes
            .overlay(alignment: .topLeading) { bubble(hover, clips: clips, pps: pps) }
            .padding(.bottom, hover == "follower" ? 34 : 0)
            .padding(12)
    }

    private static let drag = TimelineDragBox()
    private static let header = 34.0

    private static func lane(_ name: String, height: Double, width: Double, @ViewBuilder blocks: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: name).font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(width: header - 6, alignment: .leading)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(AppThemePalette.current.laneBackground(classicOpacity: 0.35))
                blocks()
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }

    private static func block(_ clip: EditClip, _ slot: TrackSlot, height: Double, pps: Double, project: VideoEditProject,
                              shotMarks: CodeShotMarks? = nil, tie: MomentTieMark? = nil) -> some View {
        ClipBlockView(clip: clip, slot: slot, height: height, pps: pps, isSelected: false, drag: drag, isDragMember: false,
                      context: ClipBlockContext(slot: slot, project: project), project: project, onDragBegin: {},
                      onDragChange: { _, _ in }, onDragEnd: {}, onTrim: { _, _ in }, onTrimEnd: {}, onMarkerPeek: { _ in },
                      shotMarks: shotMarks, tieMark: tie)
            .equatable()
    }

    /// The tooltip the hovered tick or head shows, where the strip would put it: just below the target.
    @ViewBuilder
    private static func bubble(_ hover: String?, clips: Clips, pps: Double) -> some View {
        let shatterX = header + (shotStart + 2.4) * pps
        switch hover {
        case "moment":
            // Below V2's "shatter" tick (T 26 + 4, V2 56).
            tooltip(String(format: L10n("Moment “%@”"), "shatter")).offset(x: shatterX - 50, y: 26 + 4 + 56 + 6)
        case "follower":
            // Below A2's impact head (T, V2, V1, A1, then A2's bottom edge).
            tooltip(String(format: L10n("Tied to moment “%@”"), "shatter")).offset(x: shatterX - 50, y: 26 + 56 + 56 + 44 + 44 + 4 * 4 + 6)
        default:
            EmptyView()
        }
    }

    private static func tooltip(_ text: String) -> some View {
        TooltipContent(message: .standard(Text(verbatim: text), nil), available: CGSize(width: 400, height: 200))
            .clipShape(TooltipContent.bubble)
            .fixedSize()
    }
}
