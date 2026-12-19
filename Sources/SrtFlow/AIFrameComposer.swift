import AVFoundation
import CoreImage
import Foundation
import ImageIO
import SrtFlowCore
import SwiftUI

// MARK: - 时间线在某一刻的画面（「看」用）
//
// 管什么：按预览同样的几层合成一帧：视频轨（预览那份合成：摆放、裁切、转场、渐变、藏起来的不画）→ 滤镜
// （预览那串 CIFilter）→ 盖一块（模糊 / 马赛克，`CoverCompositing`：AI 盖了之后靠它核对盖没盖住）→ 形状（导出那份 PNG）→ 文字（唯一的绘制入口 TextRenderer）→ 字幕（预览那个
// SwiftUI 视图，离屏渲）。层序同导出滤镜链（docs/architecture/text-overlays.md）。**每一层都调现成的那一份，
// 不另写**：「看」到的就是用户在预览里看到的。
// 不管什么：素材文件的帧（AIFrameSampler）、描述画面（AIFrameDescription）、拼成一张（AIContactSheet）。
//
// 合成自己建一份（`VideoEditCompositionBuilder.build`，和预览同一个函数），不借播放器上挂着的那一份：AI 刚改完
// 就来看时，预览的重建可能还在防抖里，挂着的是改之前的样子。
// A moment whose video can't be read is in `Read.missed`, never a black picture with the titles on it (that would be described as
// a dark shot); docs/bugfixes/2026-12-19-looks-drop-unread-frames.md.

enum AIFrameComposer {
    /// How long one moment's video may take (ComposedVideo); normally well under a second. A variable only so checks can shorten it.
    nonisolated(unsafe) static var momentWait: Double = 15

    /// One composed picture from macOS's image generator. A variable only so checks can put one that never answers here: whether a
    /// real one answers over media it can't read depends on the Mac (a virtual one may fail at once).
    nonisolated(unsafe) static var request: @Sendable (AVAssetImageGenerator, CMTime) async throws -> CGImage = { generator, time in
        try await generator.image(at: time).image
    }

    /// 时间线在这几个时刻的画面，每一帧都是画布那么大。
    static func frames(of state: TimelineState, at times: [Double], subtitleStyle: BurnInStyle) async throws -> AIFrameSampler.Read {
        let canvas = VideoEditCompositionBuilder.renderSize(for: state)
        let built = await VideoEditCompositionBuilder.build(from: state)
        // 合成被判无效时播放器一帧都不画，取帧器也只会给黑底：那不是素材黑，是 SrtFlow 的 bug。以前这里照样
        // 把黑帧交给 Vision，描述成「夜空」（2026-09-29 婚礼工程，指令表空出一格那次）。报错，别装作看见了。
        if let built, let video = built.videoComposition {
            let whole = CMTimeRange(start: .zero, duration: built.composition.duration)
            let valid = (try? await video.isValid(for: built.composition, timeRange: whole, validationDelegate: nil)) ?? false
            guard valid else {
                throw AIToolError(
                    "SkyCut could not render the timeline: its preview composition is invalid, so the preview would be "
                        + "black. This is a SkyCut bug, not the footage; save the project and report it."
                )
            }
        }
        // No video composition: nothing on this timeline has a picture, so black under the titles is right.
        var composed = built?.videoComposition == nil ? nil : built.map { ComposedVideo(state: state, built: $0) }
        var read = AIFrameSampler.Read()
        read.leftOut = built?.leftOut ?? []
        for time in times {
            // A cancelled look (cancel_job, AILookCall) stops here instead of decoding the rest.
            try Task.checkCancellation()
            var video: CGImage?
            if composed != nil, time < state.duration {
                video = try await composed?.picture(at: time)
                guard video != nil else {
                    read.missed.append(time)
                    continue
                }
            }
            let subtitles = await MainActor.run { subtitleImages(state, at: time, canvas: canvas, style: subtitleStyle) }
            let still = video
            read.add(await MediaReadQueue.run(on: MediaReadQueue.analysis) {
                compose(video: still, subtitles: subtitles, state: state, time: time, canvas: canvas)
            }, at: time)
        }
        return read
    }

    /// 把几层叠成一帧（同步，在 `MediaReadQueue.analysis` 上跑：CoreImage 渲染要等 GPU）。
    private static func compose(
        video: CGImage?, subtitles: [CGImage], state: TimelineState, time: Double, canvas: CGSize
    ) -> CGImage? {
        let width = Int(canvas.width), height = Int(canvas.height)
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(whole)
        if let video {
            let grid = FrameGrid(state.frameRate)
            let covers = state.renderedCovers.filter { grid.contains(time, from: $0.timelineStart, to: $0.timelineEnd) }
            let covered = CoverCompositing.apply(covers, to: graded(video, stack: FilterStack(in: state, at: time)))
            context.draw(covered, in: whole)
        }
        // 时刻先钉到工程帧的网格上（预览和导出的唯一入口），形状和文字的动画都按它求。
        let quantized = TextAnimator.quantize(time, frameRate: state.frameRate)
        // 形状：导出那张整幅透明图（位置、这一刻的入场 / 出场动画都和预览一致）。
        for shape in state.renderedShapes where shape.contains(time: time) {
            if let image = ShapePNGRenderer.image(shape, canvas: canvas, state: ShapeAnimator.state(for: shape, at: quantized)) {
                context.draw(image, in: whole)
            }
        }
        // 文字：压在形状之上、字幕之下。
        for overlay in state.renderedTextOverlays where overlay.contains(time: time) {
            let animation = TextAnimator.state(for: overlay, at: quantized, canvas: canvas, frameRate: state.frameRate)
            guard let text = TextRenderer.render(overlay, canvas: canvas, state: animation) else { continue }
            // RenderedText 的落点是左上原点，CG 是左下原点。
            context.draw(text.image, in: CGRect(
                x: text.origin.x, y: canvas.height - text.origin.y - text.size.height,
                width: text.size.width, height: text.size.height
            ))
        }
        for subtitle in subtitles { context.draw(subtitle, in: whole) }
        return context.makeImage()
    }

    /// 此刻的调色：预览挂在播放器上的就是这串 CIFilter（`FilterStack.ciFilters`），定义域同一个色彩空间。
    private static func graded(_ image: CGImage, stack: FilterStack) -> CGImage {
        let filters = stack.ciFilters()
        guard !filters.isEmpty else { return image }
        // 帧自己带着色彩空间；查表的定义域由滤镜的 inputColorSpace 管（同预览）。
        var output = CIImage(cgImage: image)
        for filter in filters {
            filter.setValue(output, forKey: kCIInputImageKey)
            guard let next = filter.outputImage else { return image }
            output = next
        }
        return gradingContext.createCGImage(
            output, from: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            format: .RGBA8, colorSpace: FilterLUT.workingColorSpace
        ) ?? image
    }

    private static let gradingContext = CIContext(options: [
        .workingColorSpace: FilterLUT.workingColorSpace, .outputColorSpace: FilterLUT.workingColorSpace
    ])

    /// 此刻的字幕：预览上画字幕的那个视图（`BurnInSubtitleOverlay`），按画布像素离屏渲一张透明图。
    @MainActor
    private static func subtitleImages(_ state: TimelineState, at time: Double, canvas: CGSize, style: BurnInStyle) -> [CGImage] {
        let scale = canvas.height / Double(BurnInStyle.referenceHeight)
        return state.subtitleScreenBlocks().compactMap { block in
            guard let display = block.display(at: time) else { return nil }
            let renderer = ImageRenderer(content: BurnInSubtitleOverlay(
                text: display.text, style: style, scale: scale, boxSize: canvas, layout: block.layout,
                highlights: display.highlights, highlight: block.highlight
            ))
            renderer.scale = 1
            renderer.isOpaque = false
            return renderer.cgImage
        }
    }
}

/// The video tracks' own picture, one asked-for moment at a time, each within `AIFrameComposer.momentWait`. Over media it can't
/// read (a damaged file, one still being copied) macOS's image generator never answers a composed request, and neither a cancel
/// nor `cancelAllCGImageGeneration` ends it (2026-12-19): that moment counts as unread, the next one gets a new generator, and the
/// files on screen then are read on their own first from that point on (a plain request answers with an error at once). So one
/// damaged file costs one such wait, not one per moment and look: each leaves AVFoundation threads waiting for good. After
/// `maxStalls` of them in one call its other moments aren't asked for.
private struct ComposedVideo {
    private static let maxStalls = 3
    private static let suspects = Suspects()

    private let state: TimelineState
    private let built: VideoEditCompositionBuilder.Built
    private var generator: AVAssetImageGenerator
    private var stalls = 0

    init(state: TimelineState, built: VideoEditCompositionBuilder.Built) {
        self.state = state
        self.built = built
        generator = Self.generator(for: built, fps: state.frameRate.fps)
    }

    /// Nil: it couldn't be read. Throws only when the caller was cancelled.
    mutating func picture(at time: Double) async throws -> CGImage? {
        guard stalls < Self.maxStalls else { return nil }
        let lookTime = TextAnimator.quantize(time, frameRate: state.frameRate)
        let clips = ClipCoverage.onScreen(in: state, at: lookTime).map(\.clip)
        nonisolated(unsafe) let generator = self.generator
        let answer: CGImage?? = await BoundedReply.within(AIFrameComposer.momentWait) {
            guard await Self.suspects.canRead(clips, at: lookTime) else { return nil }
            return try? await AIFrameComposer.request(generator, NativeSourceFrameSampler.requestedTime(for: lookTime))
        }
        guard let answer else {
            try Task.checkCancellation()
            Self.suspects.add(clips)
            self.generator = Self.generator(for: built, fps: state.frameRate.fps)
            stalls += 1
            return nil
        }
        return answer
    }

    private static func generator(for built: VideoEditCompositionBuilder.Built, fps: Int) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: built.composition)
        generator.videoComposition = built.videoComposition
        // 半帧：取到的就是这一刻显示的那一帧，又不必逐帧精确解码。
        let half = CMTime(seconds: 0.5 / Double(max(1, fps)), preferredTimescale: 6000)
        generator.requestedTimeToleranceBefore = half
        generator.requestedTimeToleranceAfter = half
        return generator
    }
}

/// The files on screen at a moment that never came (ComposedVideo).
private final class Suspects: @unchecked Sendable {
    private let lock = NSLock()
    private var files: Set<URL> = []

    func add(_ clips: [EditClip]) {
        lock.withLock { files.formUnion(clips.filter { !$0.isStillImage }.map(\.sourceURL)) }
    }

    /// Whether the suspects among these clips can be read at this moment of the timeline, each on its own.
    func canRead(_ clips: [EditClip], at time: Double) async -> Bool {
        let files = lock.withLock { self.files }
        for clip in clips where files.contains(clip.sourceURL) {
            let own = await AIFrameSampler.frames(ofVideo: clip.sourceURL, at: [clip.sourceTime(atTimeline: time)], maxSide: 64, tolerance: 0.05)
            if own.frames.isEmpty { return false }
        }
        return true
    }
}
