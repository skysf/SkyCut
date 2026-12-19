import CoreGraphics
import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - 工具：edit_clip（改一段）、freeze_frame（定格）
//
// 管什么：参数读成一份 `AIClipChange` → 需要看画面的（去黑边、对准主体）先去看 → 在副本上用纯值规则
// 算好（AIClipEdit）→ 一次 `perform` 提交 → 选中它、播放头跳过去 → 结果（含画面现在怎么放）。
// 分两步给路由：`plan` 可以 await（抽帧、识别画面），`apply` 必须同步。
// 提交复用 AIBatchEdit，只有成功候选才包撤销组（docs/architecture/mcp-edit-parameters.md）。
// 不管什么：规则本身（AIClipEdit、AIFrameFit）、说明文字（SrtFlowMCPKit/MCPTimelineTools.swift）。

@MainActor
enum AIClipTools {
    static func plan(
        _ args: AIToolArguments, _ project: VideoEditProject, state supplied: TimelineState? = nil
    ) async throws -> AIClipEditPlan {
        let state = supplied ?? project.state
        let ids = AIShortIDs(state: state)
        let id = try ids.resolve(try args.requiredString("clip_id"))
        guard let clip = state.clip(with: id) else {
            throw AIToolError("\(ids.short(id)) is not a clip. Texts and filters are changed with set_text and set_filter.")
        }
        var change = AIClipChange()
        change.start = try args.double("start")
        change.target = try args.string("track").map { try AITrackName.target($0, in: state) }
        change.sourceIn = try args.double("source_in")
        change.sourceOut = try args.double("source_out")
        change.speed = try args.double("speed")
        change.volumeDB = try args.double("volume_db")
        change.muted = try args.bool("muted")
        change.hidden = try args.bool("hidden")
        change.fadeIn = try args.double("fade_in")
        change.fadeOut = try args.double("fade_out")
        change.ripple = try args.bool("ripple") ?? false
        change.alone = try args.bool("alone") ?? false
        change.keyframes = try args.choice("keyframes", from: MCPVocabulary.keyframePolicies).flatMap(AIKeyframePolicy.init(rawValue:))
        let canvas = VideoEditCompositionBuilder.renderSize(for: state)
        var plan = AIClipEditPlan(id: id, change: change, canvas: canvas)
        plan.expectedClip = clip
        let details = try AIClipDetails(args)
        if details.touchesPicture || details.touchesSound || details.markers != nil { plan.change.details = details }
        let request = try AIFramingRequest(args)
        try AIClipParameters.validate(change)
        plan.requestedParameters = args.raw
        // 换文件（edit_clip 的 file）：探好、图片先转成静帧视频，转不了什么都不改。画面怎么放按换完之后的那段算。
        var subject = clip
        if let path = try args.string("file") {
            let replacement = try await replacement(path, for: clip, project: project)
            try ClipFileReplacement.apply(
                replacement, to: &subject, sourceStart: change.sourceIn ?? 0, stillDuration: StillImageClipFactory.stillDuration
            )
            plan.change.replacement = replacement
        }
        // 改了源范围或换了文件：先把素材扫好（只等短素材），summary 里读缓存提醒夹帧（AISourceCutCheck，MCP-36）。
        if AISourceCutCheck.movesSourceWindow(plan.change) { await AISourceCutCheck.prepare([subject]) }
        let needsPicture = request.touchesPicture || details.touchesPicture
        let needsMetadata = needsPicture || (!subject.isAudioOnly && !subject.isStillImage
            && (change.sourceIn != nil || change.sourceOut != nil || change.volumeDB != nil || change.fadeIn != nil || change.fadeOut != nil))
        if needsMetadata {
            if let info = try await AIClipReadiness.prepare(subject, project: project, needsPicture: needsPicture) {
                subject.info = info
                plan.change.probedInfo = info
            }
        }
        if request.touchesPicture {
            try requirePicture(subject)
            // Analyze the same validated source window that this edit will commit, including a simultaneous trim.
            try AIClipEdit.applySourceWindow(change, to: &subject, stillDuration: StillImageClipFactory.stillDuration)
            if let speed = change.speed { subject.speed = speed }
            var usable: CGRect?
            if request.removeBlackBars || (request.fit == .fill && request.region == nil && request.crop == nil) {
                let bars = await AIPictureProbe.blackBars(of: subject)
                if request.removeBlackBars {
                    plan.findings["black_bars"] = bars.json
                    usable = bars.active
                } else if bars.tooFewRead != nil {
                    plan.findings["black_bars"] = bars.json
                } else if let measured = bars.measured, !measured.isEmpty {
                    plan.findings["black_bars"] = AIBlackBars.json(measured)
                    plan.findings["warning"] = "The source contains baked-in black bars. fit=fill sizes the full picture; use remove_black_bars=true to frame inside the detected bars."
                }
            }
            let crop = chosenCrop(request, usable: usable)
            var focus = request.focusPoint
            var followed: AIFrameFit.Framing?
            if request.region == nil, request.fit == .fill, focus == nil, request.focus != .center,
               let found = await subjectFocus(
                   subject, canvas: canvas, active: AIFrameFit.region(of: crop ?? nil), textFirst: request.focus == .text,
                   follow: request.follow, frame: state.frameRate.secondsPerFrame * subject.speed
               ) {
                focus = found.point
                followed = found.followed
                plan.findings["subject"] = found.json
            }
            if let region = request.region {
                plan.change.framing = try AIRegionFraming.make(
                    subject, canvas: canvas, region: region, fill: request.fit == .fill, clearsKeyframes: change.keyframes == .clear
                )
                plan.requestedRegion = region
            } else {
                plan.change.framing = try followed ?? framing(request, clip: subject, canvas: canvas, crop: crop, focus: focus)
            }
        }
        return plan
    }

    static func apply(_ plan: AIClipEditPlan, _ project: VideoEditProject) throws -> AIToolResult {
        let state = project.state
        let next = try plan.applying(
            to: state, linkage: project.linkageEnabled, stillDuration: StillImageClipFactory.stillDuration,
            canvas: VideoEditCompositionBuilder.renderSize(for: state)
        )
        // 什么都没变：不提交，免得撤销栈里多一步空的。
        let changed = next != state
        var edit = AIBatchEdit(state)
        edit.next = next
        let linkage = try AIBatchEditTools.commit(edit, project, rebuildsPreview: true)
        if let clip = project.state.clip(with: plan.id) {
            AIEditorPresenter.reveal(.init(clips: [plan.id], time: clip.timelineStart), project: project)
        }
        var summary = summary(plan, old: state.clip(with: plan.id), project)
        if let followed = AILinkageReport.json(linkage, ids: AIShortIDs(state: project.state)) { summary["linkage"] = followed }
        if let packed = AILinkageReport.magnet(linkage) { summary["magnet"] = packed }
        if !changed { summary["unchanged"] = true }
        return .ok(.object(summary), changed: changed)
    }

    static func summary(_ plan: AIClipEditPlan, old: EditClip?, _ project: VideoEditProject) -> [String: JSONValue] {
        let state = project.state
        let context = AITimelineSummary.Context(
            ids: AIShortIDs(state: state), workspace: AIWorkspace.shared.current, playhead: project.clock.time,
            selection: [], renderSize: VideoEditCompositionBuilder.renderSize(for: state)
        )
        var summary = plan.summary(old: old, in: state, context: context)
        if AISourceCutCheck.movesSourceWindow(plan.change), let clip = state.clip(with: plan.id) {
            AISourceCutCheck.add(to: &summary, clips: [clip], ids: context.ids)
        }
        return summary
    }

    /// edit_clip 的 file：探好（图片先转成静帧视频，同拖图片进来那条路）才提交。点名文件夹以外的文件不在这里问：
    /// 叫 AI 先用 look 看一眼（look 会问用户、同意了记住那个文件夹），省得 edit_clip 再多一个 confirm_token。
    private static func replacement(_ path: String, for clip: EditClip, project: VideoEditProject) async throws -> ClipFileReplacement {
        let url = AIWorkspace.shared.resolve(path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw AIToolError("\(path) does not exist.") }
        guard AIWorkspace.shared.allowsReading(url, project: project) else {
            throw AIToolError(
                "\(url.lastPathComponent) is outside the opened folder. Look at it first (look file=…, which asks the user once), "
                    + "then swap it in."
            )
        }
        guard let media = await project.probeImports([url]).first else {
            throw AIToolError("SkyCut cannot use \(url.lastPathComponent) as a clip.")
        }
        switch media.kind {
        case .video:
            return ClipFileReplacement(
                url: url, kind: .video, duration: media.duration, info: media.info, hasAudio: media.info?.hasAudio ?? false
            )
        case .audio:
            return ClipFileReplacement(url: url, kind: .audio, duration: media.duration, info: nil, hasAudio: true)
        case .image:
            // 声音段换不了图片：ClipFileReplacement.apply 会说清楚，别白转一趟。
            guard !clip.isAudioOnly else {
                return ClipFileReplacement(url: url, kind: .image, duration: 0, info: nil, hasAudio: false)
            }
            guard project.canConvertStills, let ffmpeg = MediaToolchain.shared.runtime?.url else {
                throw AIClipReadiness.failure(clip, loading: true, reason: "video_engine_starting", message: "The video engine is starting; retry the image replacement shortly.")
            }
            let still = try await StillImageClipFactory.stillVideo(for: url, ffmpeg: ffmpeg)
            return ClipFileReplacement(
                url: url, kind: .image, duration: 0, info: await project.mediaProbes.probeVideo(still), hasAudio: false, stillVideo: still
            )
        }
    }

    // MARK: 画面怎么放

    private static func requirePicture(_ clip: EditClip) throws {
        guard !clip.isAudioOnly else { throw AIToolError("\(clip.name) is audio; it has no picture to crop or place.") }
        guard clip.info?.displaySize != nil else {
            throw AIToolError("SkyCut does not know the picture size of \(clip.name) yet. Try again in a moment.")
        }
    }

    /// 这次的裁切：手动裁切和去黑边二选一（AIFramingRequest 挡过），哪个给了就是哪个。
    /// 外层 nil = 两个都没给（按位置摆时沿用原来的裁切）；里层 nil = 不裁。
    private static func chosenCrop(_ request: AIFramingRequest, usable: CGRect?) -> ClipCrop?? {
        request.crop.map { AIFrameFit.crop(keeping: AIFrameFit.region(of: $0)) }
            ?? usable.map { AIFrameFit.crop(keeping: $0) }
    }

    /// 铺满时对准的主体；主体走动大、`follow` 开着就跟着走（`followed`：带位置关键帧的放法，第四块；`frame` = 一帧是几个源秒，
    /// 换镜头处两个关键帧隔这么远）。
    /// 不用裁（素材和画布同比例）就不去认；认不出来时写一句「照正中铺」、点是正中。
    private static func subjectFocus(
        _ clip: EditClip, canvas: CGSize, active: CGRect, textFirst: Bool, follow: Bool, frame: Double
    ) async -> (point: CGPoint, json: JSONValue, followed: AIFrameFit.Framing?)? {
        guard let display = clip.info?.displaySize else { return nil }
        let centre = CGPoint(x: active.midX, y: active.midY)
        let window = AIFrameFit.fillWindow(display: display, canvas: canvas, active: active, focus: centre)
        guard abs(window.width - active.width) > 0.001 || abs(window.height - active.height) > 0.001 else { return nil }
        let (samples, coverage) = await AIPictureProbe.subjectSamples(of: clip)
        let subject = AISubjectFocus.combine(samples.map(\.findings), window: window.size, textFirst: textFirst)
        var followed: AIFrameFit.Framing?
        if follow, !clip.isStillImage {
            let targets = AIFollowSubject.targets(samples, window: window.size, textFirst: textFirst)
            if AIFollowSubject.needsFollow(targets, window: window.size) {
                let cuts = await AIShotScan.cuts(of: clip)
                let path = AIFollowSubject.path(targets.points, window: window.size, active: active, cuts: cuts, frame: frame)
                followed = AIFollowSubject.framing(path, window: window.size)
            }
        }
        let json = AIPictureProbe.json(subject, window: window.size, followKeyframes: followed.map { $0.follow.count }, coverage: coverage)
        return (subject?.point ?? centre, json, followed)
    }

    /// 按 AI 说的算出裁切和摆放。`crop` 见 `chosenCrop`；`focus` 是铺满时窗对准的点（nil = 可用区域的正中）。
    private static func framing(
        _ request: AIFramingRequest, clip: EditClip, canvas: CGSize, crop: ClipCrop??, focus: CGPoint?
    ) throws -> AIFrameFit.Framing {
        switch request.fit {
        case .fit?:
            return AIFrameFit.fit(active: AIFrameFit.region(of: crop ?? nil))
        case .fill?:
            let active = AIFrameFit.region(of: crop ?? nil)
            let aim = focus ?? CGPoint(x: active.midX, y: active.midY)
            guard let filled = AIFrameFit.fill(clip, canvas: canvas, active: active, focus: aim) else {
                throw AIToolError("SkyCut cannot fill the frame with \(clip.name).")
            }
            return filled
        case nil:
            return AIFrameFit.place(
                clip, canvas: canvas, crop: crop ?? clip.crop, x: request.x, y: request.y, scale: request.scale
            )
        }
    }

    // MARK: freeze_frame

    /// 定格：和手动定格同一条路（`VideoEditProject.freezeFrame` → `runFreeze`），提交那一下包进一步撤销。
    static func freeze(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let state = project.state
        let ids = AIShortIDs(state: state)
        let time = try args.requiredDouble("time")
        let requestedDuration = try args.double("duration") ?? FreezeFrame.defaultDuration
        let duration = min(max(requestedDuration, 0.2), StillImageClipFactory.stillDuration)
        let clipID: UUID
        if let text = try args.string("clip_id") {
            clipID = try ids.resolve(text)
        } else {
            guard let clip = state.mainClips.first(where: { FreezeFrame.contains($0, at: time) }) else {
                throw AIToolError("There is no V1 clip at \(time) s. Pass clip_id for a clip on another track.")
            }
            clipID = clip.id
        }
        let undo = project.effectiveUndoManager
        let outcome = await project.freezeFrame(clipID: clipID, at: time, duration: duration) { body in
            AIUndoGrouping.step(undo, body)
        }
        switch outcome {
        case .failed(let message):
            throw AIToolError(message)
        case .frozen(let id, let usedNearestFrame, let sourceFrame):
            let fresh = AIShortIDs(state: project.state)
            guard let clip = project.state.clip(with: id) else {
                return .ok(["freeze_id": .string(fresh.short(id)), "source_frame": sourceFrame], changed: true)
            }
            AIEditorPresenter.reveal(.init(clips: [id], time: clip.timelineStart), project: project)
            var result: [String: JSONValue] = [
                "freeze_id": .string(fresh.short(id)), "source_frame": sourceFrame,
                "start": AIFormat.seconds(clip.timelineStart),
                "end": AIFormat.seconds(clip.timelineEnd),
                "timeline_duration": AIFormat.seconds(project.state.duration),
                "note": "The clip was cut at that time and the still inserted; later clips on the same track moved right by its length."
            ]
            if args.has("duration") {
                for (key, value) in AIParameterReport.make(requested: args.raw, values: ["duration": .number(clip.timelineDuration)],
                                                           reasons: ["duration": "native_freeze_duration_limits"]) { result[key] = value }
                result["limits"] = ["duration": AIEditLimits.bounds(0.2...StillImageClipFactory.stillDuration, policy: "clamp")]
            }
            if usedNearestFrame { result["warning"] = "The clip has no frame exactly at that time; the nearest one was used." }
            // 静帧后面还剩一截短的原片（不到一帧的已经拿掉了，FreezeSliver）：多半是想收在这一帧上、定格早了几帧（2026-09-29 验收）。
            if let original = state.clip(with: clipID), let tail = project.state.allClips.first(where: {
                $0.id != id && $0.sourceURL == original.sourceURL && abs($0.timelineStart - clip.timelineEnd) < 0.001
            }), tail.timelineDuration < 1 {
                result["tail_id"] = .string(fresh.short(tail.id))
                result["tail_note"] = .string(String(
                    format: "%.2f s of the clip (with its sound) still plays after the still. To end on the still, delete tail_id with delete_items.",
                    tail.timelineDuration
                ))
            }
            return .ok(.object(result), changed: true)
        }
    }
}

