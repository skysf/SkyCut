import AVFoundation
import Foundation

// MARK: - 导出图算出来的一份计划（纯值）
//
// 管什么：ffmpeg 的参数、工作目录、成片先落哪、是不是纯音频，以及混音的电平（限幅前的峰值、压了多久多深、整段响度，
// ExportAudioMixdown.Levels）—— 导出面板和 AI 的导出结果拿它告诉用户成片多响、压得深了就把主推子降下来。
// 2026-09-30 从 VideoEditExportGraph 拆出来（那个文件只许降）。
// Also which inputs ffmpeg decodes in hardware (`hardwareDecodedMovies`), and the same command without that.
// 不管什么：怎么算出来（VideoEditExportGraph.plan）、怎么跑（VideoEditExporter、VideoEditExportRun）。

extension VideoEditExportGraph {
    /// Generated movies are recoverable caches, but an unavailable visible picture must never disappear from an export. The last look, right
    /// before ffmpeg starts; the panel and the AI ask WebMotionReadiness before anything else.
    static func requireMotionCaches(_ state: TimelineState) throws {
        let missing = visibleMotions(state).map(\.sourceURL).filter { !FileManager.default.fileExists(atPath: $0.path) }
        guard !missing.isEmpty else { return }
        let cleaned = missing.contains { FileManager.default.fileExists(atPath: WebMotionClipRecord.cleanMark(beside: $0).path) }
        throw PlanError(message: cleaned
            ? L10n("The motion files were cleaned up, so there is no picture yet. Click Render Again above the preview first, then export.")
            : L10n("Motion is still being rebuilt. Wait for rendering to finish before exporting."))
    }

    static func visibleMotions(_ state: TimelineState) -> [EditClip] {
        ClipVisibility.visible((state.mainHidden ? [] : state.mainClips) + state.overlayTracks.filter { !$0.isHidden }.flatMap(\.clips))
            .filter { $0.webMotion != nil }
    }

    /// What goes before such a movie's `-i`.
    static let hardwareDecoding = ["-hwaccel", "videotoolbox"]
    /// What its scale step gets. Over footage without colour tags, or with BT.601's, ffmpeg turns the motion's BT.709 into that: its usual way
    /// leaves 10-bit 4:2:0 two levels darker (ProRes lost one at random), this one is exact. Where nothing has to be converted it costs nothing.
    static let exactColours = ":flags=bicubic+accurate_rnd+full_chroma_int"

    /// The web-motion movies of this timeline that are HEVC (SkyCut's own, docs/architecture/web-motion-renderer.md, section 8), by path:
    /// decoded in hardware, or a film full of them would export slower than it did from ProRes. Hardware and software give the same bits.
    /// Only these: SkyCut wrote them itself, so what is in them is known; footage can be anything and is decoded as it always was.
    static func hardwareDecodedMovies(in state: TimelineState) async -> Set<String> {
        var checked: Set<String> = []
        var found: Set<String> = []
        for clip in visibleMotions(state) where checked.insert(clip.sourceURL.path).inserted {
            guard let track = try? await MediaAssetCache.asset(for: clip.sourceURL).asset.loadTracks(withMediaType: .video).first,
                  let format = try? await track.load(.formatDescriptions).first,
                  CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC else { continue }
            found.insert(clip.sourceURL.path)
        }
        return found
    }

    struct Plan {
        var arguments: [String]
        var workspace: URL
        var totalDuration: Double
        /// ffmpeg 实际写入的路径：workspace 里的临时文件，不是用户选的目标——
        /// 全部成功后才由调用方原子替换过去，失败/取消都不碰用户原有文件。
        var tempOutput: URL
        /// 一点画面都没有（只选了音频）：输出纯音频文件。
        var isAudioOnly = false
        /// 混音的电平；一个出声的段都没有时是 nil。
        var audioLevels: ExportAudioMixdown.Levels?

        /// The same command with every input decoded in software; nil when nothing is decoded in hardware (VideoEditExportRun).
        var softwareArguments: [String]? {
            var kept: [String] = []
            var index = 0
            while index < arguments.count {
                let isPair = arguments[index...].starts(with: VideoEditExportGraph.hardwareDecoding)
                if !isPair { kept.append(arguments[index]) }
                index += isPair ? 2 : 1
            }
            return kept.count == arguments.count ? nil : kept
        }
    }

    struct PlanError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }
}
