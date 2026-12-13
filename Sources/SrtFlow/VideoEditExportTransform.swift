import CoreGraphics
import Foundation

// MARK: - 导出里一段画面的 Transform 滤镜链
//
// 管什么：Transform 面板那一套（裁切 → 翻转 → 缩放进摆放框 → 旋转 → 不透明度 → 画面渐变）在 ffmpeg 里的那一串，
// 外加带透明的段（静帧和视频一个判断，`EditClip.sourceAlpha`）在预乘的画面上裁切缩放、叠之前反预乘，主轨和上层轨共用。
// 不管什么：这一段在图里接到哪、和谁叠（`VideoEditExportGraph`）、时间账（trim / setpts 在调用处）。
// 2026-10-03 从 VideoEditExportGraph.swift 拆出来（那个文件在行数基线里只许降，见 docs/architecture/coding-standards.md）。

enum ExportTransformChain {
    /// 摆放框的像素尺寸收成正偶数：yuv420 要偶数，scale 不吃 0。
    private static func evenPixel(_ value: Double) -> Int {
        max(2, Int((value / 2).rounded()) * 2)
    }

    /// Transform 面板的完整滤镜链（接在 fps=<工程帧率> 之后）：
    /// 裁切 → 翻转 → 缩放进摆放框 → 旋转（rgba 透明角）→ 不透明度 → 画面渐变。
    /// 定位用中心表达式 —— 旋转会把输出框撑大（rotw/roth），
    /// 只有中心是不变量。时间账与预览的 fittingTransform 完全同构。
    ///
    /// - Parameter fades: **已经过转场仲裁**的画面渐变窗口（`VideoFade.effective`）。
    ///   渐变挂在链的最末尾，`st` 才对得上时间线秒（见 VideoEditVideoFade.swift）。
    /// - Parameter scaleFlags: more options for the scale step (`VideoEditExportGraph.exactColours`).
    static func steps(
        clip: EditClip,
        renderSize: CGSize,
        fades: FadeWindow,
        scaleFlags: String = ""
    ) -> (chain: String, overlayX: String, overlayY: String) {
        let target = clip.resolvedPlacement(canvas: renderSize)
            .frame(in: renderSize)
        var steps: [String] = []
        // 带透明的段：先换成预乘的画面（和预览的合成器同一种约定），在它上面裁切缩放（边缘不发黑），缩放完再反预乘交给
        // overlay（它按直通混合）。认文件里的标记：预乘的（没有标记的也算）标明预乘，直通的标明直通再预乘
        //（docs/architecture/freeze-frame.md 第 4a3 节）。
        steps += premultipliedEntry(clip.sourceAlpha)
        if let crop = clip.crop, !crop.isEmpty, let display = clip.info?.displaySize {
            let rect = crop.rect(in: display)
            // 4:2:0 的奇数边界不能直接裁 YUV：色度仍从隔壁的采样格起，放大局部时整幅色边会错开。
            // 先转完整画面的 RGBA 再精确裁，和原生预览的像素窗口一致；偶数边界保留原轻量路径。
            if [rect.minX, rect.minY, rect.width, rect.height].contains(where: { Int($0.rounded()) % 2 != 0 }) {
                // The turn into RGBA is a colour conversion of its own: it gets the same options.
                if !scaleFlags.isEmpty { steps.append("scale=iw:ih" + scaleFlags) }
                steps.append("format=rgba")
            }
            steps.append(
                "crop=\(Int(rect.width.rounded())):\(Int(rect.height.rounded())):" +
                "\(Int(rect.minX.rounded())):\(Int(rect.minY.rounded())):exact=1"
            )
        }
        if clip.flippedHorizontally { steps.append("hflip") }
        if clip.flippedVertically { steps.append("vflip") }
        steps.append("scale=\(evenPixel(target.width)):\(evenPixel(target.height))" + scaleFlags)
        if clip.sourceAlpha != .opaque { steps.append("unpremultiply=inplace=1") }
        steps.append("setsar=1")
        let rotated = abs(clip.rotationDegrees) > 0.01
        let translucent = clip.opacity < 0.999
        // 渐变是在 alpha 上做的，没有 alpha 通道 `fade=…:alpha=1` 就是空转。
        if rotated || translucent || !fades.isEmpty { steps.append("format=rgba") }
        if rotated {
            let radians = VideoEditExportGraph.fmt(clip.rotationDegrees * .pi / 180)
            steps.append("rotate=\(radians):ow=rotw(\(radians)):oh=roth(\(radians)):c=black@0")
        }
        if translucent { steps.append("colorchannelmixer=aa=\(VideoEditExportGraph.fmt(clip.opacity))") }
        return (
            steps.joined(separator: ",")
                + VideoFade.filterSteps(fades, timelineDuration: clip.timelineDuration),
            "\(Int(target.midX.rounded()))-w/2",
            "\(Int(target.midY.rounded()))-h/2"
        )
    }

    /// 带透明的段进链的第一步：换成标明了预乘的画面。ffmpeg 8 起 premultiply / unpremultiply 看帧上的 alpha_mode，
    /// 不标就原样放过去 —— 所以预乘的也要标明，直通的先标明直通再预乘。主轨的轻量路径也用它：收尾丢掉 alpha 之前换成预乘
    /// （= 压在黑底上，和预览垫的黑底一样）。
    static func premultipliedEntry(_ alpha: SourceAlpha) -> [String] {
        switch alpha {
        case .opaque: return []
        case .premultiplied: return ["setparams=alpha_mode=premultiplied"]
        case .straight: return ["setparams=alpha_mode=straight", "premultiply=inplace=1"]
        }
    }
}
