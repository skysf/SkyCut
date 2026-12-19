import AppKit
import SwiftUI
import SrtFlowCore
@testable import SrtFlow

// The code-shots pictures' timeline (scripts/render-code-shots.sh): a code shot on V2 whose movie records four moments (three
// shown, one trimmed out) and a part seam, drawn with a simpler method after running out of graphics memory; a picture on V1, a
// narration on A1 and an impact on A2 tied to "shatter" (on it), a thud on A2 tied to "settle" (off it, as with the Linkage switch
// off: still tied, not followed), and a title tied to "shatter"; on V3 (not drawn here) a shot with moments only, for the
// inspector. The production blocks (ClipBlockView, TextBlockView) in lanes like the timeline's, each making its marks from its own
// records, as the timeline does; a hover picture adds the tooltip bubble the strip would show (the real one is a panel of its own,
// which a window capture can't hold). Only images, no verdicts.

@MainActor
enum CodeShotsScene {
    static let shotStart = 1.0
    /// The shot's moments, seconds into its 5.875 s page at 30 fps, on the frames its render drew them (the last one inside the
    /// render but trimmed out of the 5.4 s piece, so its block draws three).
    static let moments = [WebMotionClipMoment(name: "crack", frame: 33, time: 1.1), WebMotionClipMoment(name: "shatter", frame: 72, time: 2.4),
                          WebMotionClipMoment(name: "settle", frame: 138, time: 4.6),
                          WebMotionClipMoment(name: "after_the_long_shatter_echo", frame: 168, time: 5.6)]
    /// Frames 0…89 kept from an earlier page, 90…175 drawn again: the seam at 3 s.
    static let parts = WebMotionClipParts(frameCount: 176, encodes: [.init(source: 0, firstFrame: 90), .init(source: 1, firstFrame: 0)],
                                          parts: [.init(start: 0, end: 90, encode: 1, drawn: ""), .init(start: 90, end: 176, encode: 0, drawn: "")],
                                          base: String(repeating: "b", count: 64), format: "hevc", hasAlpha: false)

    struct Clips {
        var picture: EditClip
        var shot: EditClip
        /// The same page with its moments only (no earlier part, drawn as asked), on V3: the inspector's second picture.
        var plainShot: EditClip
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
        // Drawn on this Mac (its own versions), so the inspector says nothing about another system.
        let versions = WebMotionEnvironment.versions
        var plainShot = EditClip(sourceURL: try file("motion-glass.mov"), sourceDuration: 5.4, timelineStart: shotStart)
        plainShot.webMotion = WebMotionClipRecord(
            page: page, parametersJSON: ##"{"glass":"#d9a441","title":"The glass"}"##, name: "01s · glass",
            // The page's own labels, shown as the page wrote them (as any page's are), in every language.
            parameterFields: [.init(key: "glass", label: "Glass colour", kind: .color), .init(key: "title", label: "Title")],
            duration: 5.875, width: 1920, height: 1080, fps: 30,
            provenance: WebMotionClipProvenance(fingerprint: String(repeating: "a", count: 64), renderer: versions.renderer,
                                                macOS: versions.macOS, macOSBuild: versions.macOSBuild, webKit: versions.webKit,
                                                moments: moments))
        var shot = EditClip(sourceURL: try file("motion-glass-parts.mov"), sourceDuration: 5.4, timelineStart: shotStart)
        shot.webMotion = plainShot.webMotion
        shot.webMotion?.parts = parts
        shot.webMotion?.earlier = [WebMotionEarlierPage(page: page, parametersJSON: ##"{"glass":"#ffffff","title":"The glass"}"##, fonts: [])]
        shot.webMotion?.provenance?.method = WebMotionClipMethod(used: "webgl2", wanted: "webgpu", why: "The graphics device ran out of memory.",
                                                                 kind: "out_of_memory")
        let shatter = shotStart + 2.4
        func tied(_ clip: EditClip, to moment: String, at second: Double) -> EditClip {
            var clip = clip
            clip.momentTie = MomentTie(shot: shot.id, moment: moment, anchor: second, offset: 0)
            return clip
        }
        var title = TextOverlay(text: "THE GLASS", timelineStart: shatter, duration: 2.0, row: 0)
        title.momentTie = MomentTie(shot: shot.id, moment: "shatter", anchor: 0, offset: 0)
        let clips = Clips(
            picture: EditClip(sourceURL: try file("Kitchen window.mov"), sourceDuration: 8, timelineStart: 0),
            shot: shot, plainShot: plainShot,
            narration: tied(EditClip(sourceURL: try file("Narration 04.m4a"), isAudioOnly: true, sourceDuration: 3.6, timelineStart: 2.9),
                            to: "shatter", at: shatter - 2.9),
            impact: tied(EditClip(sourceURL: try file("Glass impact.wav"), isAudioOnly: true, sourceDuration: 0.8, timelineStart: 3.3),
                         to: "shatter", at: shatter - 3.3),
            // Off "settle" (5.625 s), as with the Linkage switch off: its tied second 0.1 s into it.
            thud: tied(EditClip(sourceURL: try file("Settle thud.wav"), isAudioOnly: true, sourceDuration: 0.6, timelineStart: 6.0),
                       to: "settle", at: 0.1),
            title: title)
        var state = TimelineState()
        state.mainClips = [clips.picture]
        state.overlayTracks = [EditLane(clips: [clips.shot]), EditLane(clips: [clips.plainShot])]
        state.audioTracks = [EditLane(clips: [clips.narration]), EditLane(clips: [clips.impact, clips.thud])]
        state.textOverlays = [clips.title]
        state.assignMissingTrackColors()
        return (state, clips)
    }

    /// The lanes at `pps` points a second; `hover` adds the bubble a tick ("moment") or a follower's head ("follower") shows.
    static func view(_ clips: Clips, project: VideoEditProject, pps: Double, hover: String? = nil) -> some View {
        let lanes = VStack(alignment: .leading, spacing: 4) {
            lane("T", height: 26, width: 8 * pps) {
                TextBlockView(overlay: clips.title, pps: pps, isSelected: false, drag: drag, isDragMember: false, onSelect: { _ in },
                              onEdit: {}, onDragBegin: {}, onDragChange: { _, _ in }, onDragEnd: {}, canTrim: true, onTrim: { _, _ in },
                              onTrimEnd: {}, onToggleHidden: {}, onClipboard: { _ in }, project: project, onMarkerPeek: { _ in })
                    .equatable()
            }
            lane("V2", height: 56, width: 8 * pps) { block(clips.shot, .overlay(0), height: 56, pps: pps, project: project) }
            lane("V1", height: 56, width: 8 * pps) { block(clips.picture, .main, height: 56, pps: pps, project: project) }
            lane("A1", height: 44, width: 8 * pps) { block(clips.narration, .audio(0), height: 44, pps: pps, project: project) }
            lane("A2", height: 44, width: 8 * pps) {
                block(clips.impact, .audio(1), height: 44, pps: pps, project: project)
                block(clips.thud, .audio(1), height: 44, pps: pps, project: project)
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

    private static func block(_ clip: EditClip, _ slot: TrackSlot, height: Double, pps: Double, project: VideoEditProject) -> some View {
        ClipBlockView(clip: clip, slot: slot, height: height, pps: pps, isSelected: false, drag: drag, isDragMember: false,
                      context: ClipBlockContext(slot: slot, project: project), project: project, onDragBegin: {},
                      onDragChange: { _, _ in }, onDragEnd: {}, onTrim: { _, _ in }, onTrimEnd: {}, onMarkerPeek: { _ in })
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
