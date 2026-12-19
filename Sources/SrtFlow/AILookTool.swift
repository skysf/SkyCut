import AVFoundation
import CoreGraphics
import ImageIO
import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - 工具：look（「看」）
//
// 管什么：两种看法 —— 不给 file 看**时间线**（成片在那一刻的样子：所有视频轨、裁切摆放、滤镜、形状、文字、字幕，
// AIFrameComposer 合成），给 file 看**素材文件**（挑镜头用，AIFrameSampler 抽帧）。几帧拼成一张（AIContactSheet），
// 每帧配一段文字描述（AIFrameDescription：Vision 认出来的东西、字、亮度、黑边）。看不了图的模型传 image=false，
// 只拿文字。方案第 31 条（2026-09-27 实测：AI 看不见画面，只好拿用户电脑上的 ffmpeg 抽帧）。
// 第四块加的两种看法各在自己的文件里：shots=true 把一个文件分成镜头（AILookShots），files 一次看好几个文件（AILookFiles）；
// 第五块的 text_scan=true 扫一遍画面里的字（AILookText）。
// 不管什么：合成 / 抽帧 / 描述 / 拼图本身（各自的文件）、说明文字（SrtFlowMCPKit/MCPSenseTools.swift）。
//
// 只读：不改工程、不动界面（不挪播放头、不摆窗口）。点名文件夹以外的文件照「动硬盘才问」的规矩先问。
// Each way of looking reads the project only before its first await and then lets the project's line go (AICallLines.letGo()): edits
// and looks sent after it do not wait for its frames; shots=true too (since 2026-12-19, Neural Engine plan 7.1).
// Every frame's Vision work shares one 60 s budget (NeuralBudget) through NeuralWork; a frame past it says "not checked" and why,
// and the answer's vision_coverage counts what was described.
// A cancelled look (cancel_job on a look that became a job, AILookCall) stops between frames.
// Timeline frames also say which edges and corners of the canvas no picture covers (`uncovered`, AIPictureCoverage: from the clips'
// geometry, the same that decides get_timeline's fills_frame; docs/architecture/preview-free-transform.md).
// sound=[…] draws the timeline's sound under timeline frames (MCP-66): rows and seconds in AISoundStripRequest, the engine's render
// in AISoundStripMeasure (alongside the frames), the strip in AISoundStripDrawing; `finish` stacks it under the sheet.

@MainActor
enum AILookTool {
    static let maxFrames = 12

    static func look(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let size = try args.choice("size", from: AIContactSheet.Size.allCases.map(\.rawValue))
            .flatMap(AIContactSheet.Size.init(rawValue:)) ?? .medium
        let wantsImage = try args.bool("image") ?? true
        if let count = try args.int("count"), !(1...maxFrames).contains(count) {
            throw AIToolError("count must be between 1 and \(maxFrames).")
        }
        try AISoundStripRequest.refuseOutsideTimeline(args)
        if try args.bool("shots") == true {
            // Lets the project's line go once it has read its target and label (AILookShots).
            return try await AILookShots.look(args, project, size: size, wantsImage: wantsImage)
        }
        if try args.bool("text_scan") == true {
            return try await AILookText.look(args, project)
        }
        if let files = try args.stringArray("files") {
            return try await AILookFiles.look(files, args, project, size: size, wantsImage: wantsImage)
        }
        if let path = try args.string("file") {
            return try await lookAtFile(path, args, project, size: size, wantsImage: wantsImage)
        }
        return try await lookAtTimeline(args, project, size: size, wantsImage: wantsImage)
    }

    // MARK: 时间线

    private static func lookAtTimeline(
        _ args: AIToolArguments, _ project: VideoEditProject, size: AIContactSheet.Size, wantsImage: Bool
    ) async throws -> AIToolResult {
        let state = project.state, projectURL = project.documentURL
        guard !state.isEmpty else { throw AIToolError("The timeline is empty. Add clips first, or pass file to look at a media file.") }
        let ids = AIShortIDs(state: state)
        var times = try requestedTimes(args)
        var clipSpan: ClosedRange<Double>?
        if times.isEmpty, let clipText = try args.string("clip_id") {
            let id = try ids.resolve(clipText)
            guard let clip = state.clip(with: id) else { throw AIToolError("\(clipText) is not a clip.") }
            times = AIFrameSampler.times(from: clip.timelineStart, to: clip.timelineEnd, count: try args.int("count") ?? 4)
            clipSpan = clip.timelineStart...clip.timelineEnd
        }
        if times.isEmpty { times = [project.clock.time] }
        let lastFrame = max(0, state.duration - 1 / Double(max(1, state.frameRate.fps)))
        if let beyond = times.first(where: { $0 > state.duration + 0.001 }) {
            throw AIToolError("The timeline is \(String(format: "%.2f", state.duration)) s long; \(beyond) s is past the end.")
        }
        times = times.map { min(max(0, $0), lastFrame) }
        // sound=[…]: which rows and seconds to draw under the frames (MCP-66), checked before anything renders.
        let sound = try AISoundStripRequest.parse(args, state: state, times: times, clipSpan: clipSpan)
        // Everything below reads only `state` and `times`: the calls behind this look may go now (AICallLines).
        AICallLines.letGo()
        // The sound renders on its own queue while the frames are composed.
        async let strip = AISoundStripMeasure.strip(sound, state: state)
        let read = try await AIFrameComposer.frames(
            of: state, at: times, subtitleStyle: state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle)
        )
        guard !read.frames.isEmpty else {
            throw AIToolError("SkyCut could not render the timeline at those times: no file on screen then could be read (damaged, or still "
                + "being copied?). Look at them one by one with file.")
        }
        // One budget for the whole look's Vision work (Neural Engine plan 7): past it, frames say "not checked".
        let budget = NeuralBudget(seconds: NeuralBudget.look)
        var coverage = AIVisionCoverage()
        let described = try await entries(times, read, budget: budget, coverage: &coverage).map { time, entry -> JSONValue in
            var entry = entry
            entry["on_screen"] = onScreen(state, at: time, ids: ids)
            // Bare edges and corners of the canvas, from the clips' geometry (never from dark pixels): AIPictureCoverage.
            if let uncovered = AIPictureCoverage.uncovered(state, at: time) { entry["uncovered"] = uncovered }
            return .object(entry)
        }
        let canvas = VideoEditCompositionBuilder.renderSize(for: state)
        var payload: [String: JSONValue] = [
            "looked_at": "timeline",
            "canvas": ["width": .number(Double(Int(canvas.width))), "height": .number(Double(Int(canvas.height)))],
            "frames": .array(described),
            "vision_coverage": coverage.json
        ]
        await AIMotionFiles.reporting(state, projectURL: projectURL, at: times, in: &payload)
        let missingMovies = payload["motions_without_picture"]?["clips"]?.arrayValue ?? []
        let without = AIClipsWithoutPicture.onScreen(state, at: times, leftOut: read.leftOut)
            .map { JSONValue.string(ids.short($0.id)) }.filter { !missingMovies.contains($0) }
        if !without.isEmpty {
            payload["clips_without_picture"] = [
                "clips": .array(without),
                "note": .string("Their files can't be opened or have nothing in the part used (moved, on an ejected drive, replaced by a "
                    + "shorter one, still being written or converted), so the preview and these pictures leave them out: what is black or "
                    + "bare there isn't the film's. Look at each with file to see why.")
            ]
        }
        return finish(&payload, frames: read.frames, size: size, wantsImage: wantsImage, sound: try await strip)
    }

    /// 这一刻画面上有谁：看得见的片段（哪条轨）、文字、字幕 —— 看不了图的模型靠它对上号。
    private static func onScreen(_ state: TimelineState, at time: Double, ids: AIShortIDs) -> JSONValue {
        // The same clips the uncovered field counts (ClipCoverage.onScreen).
        let clips: [JSONValue] = ClipCoverage.onScreen(in: state, at: time).map { slot, clip in
            .string("\(ids.short(clip.id)) \(clip.name) (\(AITrackName.name(of: slot)))")
        }
        var object: [String: JSONValue] = ["clips": .array(clips)]
        let texts = state.renderedTextOverlays.filter { $0.contains(time: time) }
        if !texts.isEmpty { object["texts"] = .array(texts.map { .string($0.number != nil ? $0.settledText : $0.text) }) }
        let subtitles = state.subtitleScreenBlocks().compactMap { $0.text(at: time) }
        if !subtitles.isEmpty { object["subtitles"] = .array(subtitles.map { .string($0) }) }
        return .object(object)
    }

    // MARK: 素材文件

    private static func lookAtFile(
        _ path: String, _ args: AIToolArguments, _ project: VideoEditProject, size: AIContactSheet.Size, wantsImage: Bool
    ) async throws -> AIToolResult {
        let url = AIWorkspace.shared.resolve(path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw AIToolError("\(path) does not exist.") }
        if let ask = try AIWorkspace.shared.confirmReading([url], verb: "look at", args: args, project: project) {
            return ask
        }
        // A file look does not read the timeline: the calls behind it may go now (AICallLines).
        AICallLines.letGo()
        let read: AIFrameSampler.Read
        var times: [Double] = [0]
        var realSize: JSONValue?
        if MediaFileTypes.isImage(url) {
            read = AIFrameSampler.still(url, maxSide: 1600)
            realSize = imageSize(url)
        } else {
            let asset = MediaAssetCache.asset(for: url).asset
            // A file macOS can't open (damaged, still being written) isn't one without a picture.
            guard let tracks = try? await asset.loadTracks(withMediaType: .video) else {
                throw AIToolError(await AIUnreadableVideo.reason(for: url))
            }
            guard !tracks.isEmpty else { throw AIToolError("\(url.lastPathComponent) has no picture. Use listen to measure its sound.") }
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            times = try requestedTimes(args)
            if times.isEmpty {
                let from = min(max(0, try args.double("source_in") ?? 0), duration)
                let to = min(max(from, try args.double("source_out") ?? duration), duration)
                times = AIFrameSampler.times(from: from, to: to, count: try args.int("count") ?? 6)
            }
            times = times.map { min(max(0, $0), max(0, duration - 0.05)) }
            read = await AIFrameSampler.frames(ofVideo: url, at: times, maxSide: 1280, tolerance: 0.1)
            // 文件本身多大、几帧（不是发给 AI 的缩略图的尺寸：看成片的时候 AI 拿那个当成了成片的尺寸）。
            if let info = await project.mediaProbes.probeVideo(url) {
                realSize = AIVideoSize.file(
                    width: Int(info.displaySize.width), height: Int(info.displaySize.height),
                    fps: info.frameRate, duration: info.duration
                )
            }
        }
        // 一帧都取不出来：说为什么（hev1、这台 Mac 解不开、文件不在了）、怎么办（compress_videos 转一份）。
        guard !read.frames.isEmpty else { throw AIToolError(await AIUnreadableVideo.reason(for: url)) }
        let budget = NeuralBudget(seconds: NeuralBudget.look)
        var coverage = AIVisionCoverage()
        let described = try await entries(times, read, budget: budget, coverage: &coverage).map { JSONValue.object($0.entry) }
        var payload: [String: JSONValue] = [
            "looked_at": .string(AIWorkspace.shared.display(url)),
            "frames": .array(described),
            "vision_coverage": coverage.json
        ]
        if let realSize { payload[MediaFileTypes.isImage(url) ? "image" : "video"] = realSize }
        if let first = read.frames.first?.image {
            payload["pictures_scaled_to"] = AIVideoSize.sentImage(width: first.width, height: first.height)
        }
        return finish(&payload, frames: read.frames, size: size, wantsImage: wantsImage)
    }

    /// 图片本身的像素宽高（ImageIO 只读文件头，不解码）。
    private static func imageSize(_ url: URL) -> JSONValue? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return ["width": .number(Double(width)), "height": .number(Double(height))]
    }

    // MARK: 共用

    /// `time` 或 `times`（最多 12 个）。
    private static func requestedTimes(_ args: AIToolArguments) throws -> [Double] {
        var times: [Double] = []
        if let time = try args.double("time") { times.append(time) }
        if let list = try args.array("times") {
            for item in list {
                guard case .number(let value) = item, value.isFinite else { throw AIToolError("Every entry of times must be a number.") }
                times.append(value)
            }
        }
        guard times.count <= maxFrames else { throw AIToolError("Look at most \(maxFrames) moments per call.") }
        return times
    }

    /// One entry per moment asked for, in the order asked: what its picture shows, or that it couldn't be read (it counts in
    /// `coverage`, and nothing is said about what it shows).
    private static func entries(
        _ times: [Double], _ read: AIFrameSampler.Read, budget: NeuralBudget, coverage: inout AIVisionCoverage
    ) async throws -> [(time: Double, entry: [String: JSONValue])] {
        coverage.count(missed: read.missed.count)
        var result: [(time: Double, entry: [String: JSONValue])] = []
        for time in times {
            try Task.checkCancellation()
            var entry: [String: JSONValue] = ["time": AIFormat.seconds(time), "picture": AIFrameDescription.unread]
            if let frame = read.frames.first(where: { $0.time == time }) {
                entry = await describe(frame, budget: budget, coverage: &coverage).objectValue ?? [:]
            }
            result.append((time, entry))
        }
        return result
    }

    /// 一帧的文字描述：Vision 认一遍（缩小到 768 再认，够用又快）, within the look's budget; `coverage` counts the frame.
    static func describe(_ frame: AIFrameSampler.Frame, budget: NeuralBudget, coverage: inout AIVisionCoverage) async -> JSONValue {
        let small = AIContactSheet.scaled(frame.image, maxSide: 768) ?? frame.image
        let vision = await AIVision.analyze(small, [.subject, .labels, .text], budget: budget)
        coverage.count(vision)
        return AIFrameDescription.describe(.init(time: frame.time,
                                                luma: AIBlackBars.luma(of: frame.image, maxSide: AIBlackBars.measurementSide), vision: vision))
    }

    /// 拼图、写上「图怎么读」，装进结果。每格标它的时刻，给了 `labels` 就标那个。
    /// With `sound` (look sound=…, inspect_video's evidence sheet; MCP-66) the strip goes under the sheet, each tile is numbered
    /// #1, #2, … (the strip marks where each lies), and the result carries `sound` (AISoundStrip.json) with or without the picture.
    static func finish(
        _ payload: inout [String: JSONValue], frames: [AIFrameSampler.Frame], labels: [String]? = nil,
        size: AIContactSheet.Size, wantsImage: Bool, sound: AISoundStrip? = nil
    ) -> AIToolResult {
        var strip = sound
        strip?.marks = frames.map(\.time)
        if let strip { payload["sound"] = strip.json }
        var result = AIToolResult.ok(.object(payload))
        guard wantsImage else { return result }
        let labelled = frames.enumerated().map { index, frame in
            let label = labels.flatMap { index < $0.count ? $0[index] : nil } ?? String(format: "%.2fs", frame.time)
            return (label: strip == nil ? label : "#\(index + 1) \(label)", image: frame.image)
        }
        var picture = AIContactSheet.draw(labelled, size: size)
        if let sheet = picture, let strip { picture = AISoundStripDrawing.stack(sheet, with: strip, minimumWidth: size.singleLongSide) }
        guard let picture, let jpeg = AIContactSheet.jpeg(picture) else {
            payload["image"] = "SkyCut could not draw the picture; the descriptions above are all there is."
            return .ok(.object(payload))
        }
        var notes: [String] = []
        if frames.count > 1 {
            let aspect = Double(frames[0].image.width) / Double(max(1, frames[0].image.height))
            let grid = AIContactSheet.grid(count: frames.count, aspect: aspect)
            let numbered = strip == nil ? "" : " #n"
            notes.append(
                "One picture: \(grid.columns) columns × \(grid.rows) rows, read left to right, top to bottom; "
                + (labels == nil ? "each frame is labelled\(numbered) with its time." : "each frame is labelled\(numbered) as in the list above.")
            )
        }
        if let strip { notes.append(AISoundStripDrawing.reading(strip)) }
        if !notes.isEmpty { payload["image"] = .string(notes.joined(separator: " ")) }
        result = .ok(.object(payload))
        result.images = [jpeg]
        return result
    }
}
