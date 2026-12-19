import AVFoundation
import Foundation
import SrtFlowMCPKit

// MARK: - look 的 text_scan=true：扫一遍画面里的字
//
// 管什么：一个视频文件（或时间线上一段用到的那一截）每隔约 2 秒认一帧字（AIVision 的 accurate，带框），最多
// `maxFrames` 帧（长的就摊开），交给 AITextRegions 叠起来统计：烧进去的字幕带、固定的字（水印、台标）、满屏的字。
// 方案第 55 条（2026-09-28 用户转来的 AI 反馈：look 只回字不回位置，只好一帧帧抽出来猜）。只回文字，不拼图 ——
// 要看哪一帧照常调 look。看的是时间线上的一段时，再对一遍这一段期间显示的工程字幕撞没撞上认出来的字（AISubtitleOverlaps）。
// 不管什么：怎么统计（AITextRegions）、看哪个（AILookTarget）、字幕的框怎么算（AISubtitleBoxes）。
//
// 只读。点名文件夹以外的文件照规矩问一次。
// Vision's work shares the look's 60 s budget (NeuralBudget); scanned_frames and every in_frames count only frames it
// described. That no text stays on screen, and that the subtitles are clear of it, it says only with every frame asked for read and
// described; with one missing (it couldn't be read, or Vision didn't check it) it says how many it looked at and why not the rest,
// beside the text and the collisions it did find (collisions only from half the frames on; Neural Engine plan 7.2).

@MainActor
enum AILookText {
    static let spacing = 2.0
    static let maxFrames = 24

    static func look(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let target: AILookTarget
        switch try AILookTarget.resolve(args, project, option: "text_scan", stillImage: {
            "\($0) has no moving picture to scan; look at it without text_scan (the description lists its words and where they are)."
        }) {
        case .ask(let question): return question
        case .target(let found): target = found
        }
        // What this scan needs from the project, read before its first await; then the calls behind it may go (AICallLines).
        let state = project.state
        let label = target.label(project)
        AICallLines.letGo()
        guard let duration = try? await MediaAssetCache.asset(for: target.url).asset.load(.duration).seconds else {
            throw AIToolError(await AIUnreadableVideo.reason(for: target.url))
        }
        let upper = min(target.range.upperBound, duration)
        let lower = min(target.range.lowerBound, upper)
        guard upper - lower > 0.2 else { throw AIToolError("There is nothing to scan between \(lower) and \(upper) s.") }
        let count = min(maxFrames, max(3, Int(((upper - lower) / spacing).rounded(.up))))
        let read = await AIFrameSampler.frames(
            ofVideo: target.url, at: AIFrameSampler.times(from: lower, to: upper, count: count), maxSide: 1280, tolerance: 0.5
        )
        guard !read.frames.isEmpty else { throw AIToolError(await AIUnreadableVideo.reason(for: target.url)) }
        // Only frames Vision described count, so every share's denominator is the described frames (Neural Engine plan 7.2).
        var scanned: [AITextRegions.Frame] = []
        let budget = NeuralBudget(seconds: NeuralBudget.look)
        var coverage = AIVisionCoverage()
        coverage.count(missed: read.missed.count)
        for frame in read.frames {
            try Task.checkCancellation()
            let answer = await AIVision.analyze(frame.image, .text, budget: budget)
            coverage.count(answer)
            if let findings = answer.findings { scanned.append(.init(time: frame.time, texts: findings.texts)) }
        }
        let report = AITextRegions.report(scanned)
        let timeline: (Double) -> Double = { target.clip?.timelineTime(atSource: $0) ?? $0 }
        var payload = AITextRegions.json(report, timeline: timeline)
        // A frame that wasn't looked at may show text, and text that stays needs three sightings: only with every frame described
        // is "no text stays on screen" an answer, or the list of what does complete. Text that was seen stays in it, its shares over
        // the described frames.
        let partly = coverage.complete ? nil
            : "not checked\(coverage.mostlyDescribed ? " in full" : ""): Vision described \(coverage.described) of \(coverage.of) frames (\(coverage.reasons))"
        if let partly {
            payload["found"] = .string(partly + (payload["found"] == nil ? "; other text may stay on screen too"
                : "; whether text stays on screen isn't known"))
        }
        // 看的是时间线上的一段：再给出盖住它的 set_shape 参数（源画面上的框换成画布上的；方案第 56 条）。
        if let clip = target.clip {
            let canvas = VideoEditCompositionBuilder.renderSize(for: state)
            AICoverBox.annotate(&payload, report: report, clip: clip, canvas: canvas, timeline: timeline)
            // 这一段期间显示的工程字幕，哪几句画在认出来的字上面（2026-10-15 用户转来的反馈：三行字幕碰到左下角的台标）。
            if coverage.mostlyDescribed {
                AISubtitleOverlaps.annotate(
                    &payload, report: report, clip: clip, state: state,
                    style: state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle), canvas: canvas,
                    ids: AIShortIDs(state: state)
                )
            }
            if let partly, (payload["subtitle_overlaps"]?.arrayValue ?? []).isEmpty, !AISubtitleOverlaps.lines(in: state, during: clip).isEmpty {
                payload["subtitle_overlaps"] = .string(partly + ", so SkyCut can't say that the subtitles are clear of text")
                payload["subtitle_overlaps_hint"] = nil
            }
        }
        payload["looked_at"] = .string(label)
        payload["scanned_frames"] = .number(Double(scanned.count))
        payload["vision_coverage"] = coverage.json
        payload["every_seconds"] = AIFormat.seconds((upper - lower) / Double(count))
        payload["note"] = .string(
            "Boxes are [x, y, width, height] as fractions of the source picture from its top left; in_frames is the share of "
                + "scanned frames that show it. Times are " + (target.clip == nil ? "seconds in the file." : "timeline seconds.")
        )
        return .ok(.object(payload))
    }
}
