import AVFoundation
import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// Frames SkyCut couldn't read (docs/bugfixes/2026-12-19-looks-drop-unread-frames.md): every look counts the moments asked for, says
// which ones it couldn't read (apart from the ones Vision didn't check) and concludes nothing from them. A real file that is
// damaged after its first seconds (its last three quarters cut off, so macOS opens it and can't decode what is missing) goes
// through the real tools; Vision is a stand-in that answers at once and sees nothing, so any "nothing there" comes from SkyCut.
// Whether macOS's image generator then fails at once or never answers depends on the Mac (a CI runner is a virtual one), so that a
// picture that never comes is waited for only so long is checked apart, with a generator of the check's own that never answers.

@MainActor func runUnreadFrameChecks(_ folder: URL) async throws {
    group("unread frames: looks, text_scan, subject focus, black bars and inspect_video on a file damaged after about 6 s")
    let saved = (AIVision.performer, AIFrameComposer.momentWait)
    AIVision.performer = { _, _ in AIVision.Findings() }
    AIFrameComposer.momentWait = 5
    defer { (AIVision.performer, AIFrameComposer.momentWait) = saved }
    AIWorkspace.shared.register(folder)
    let damaged = folder.appendingPathComponent("damaged.mp4"), whole = folder.appendingPathComponent("shots.mp4")
    let info = try await MediaProbe.probe(url: damaged, ffmpeg: nil).get()
    checkEqual(Int(info.duration.rounded()), 24, "the damaged file still says it is 24 s long")
    guard let project = OpenProjects.shared.newProject(savingAs: folder.appendingPathComponent("unread.skycut"), placement: .background) else {
        check(false, "could not make a background project: \(OpenProjects.shared.failure ?? "?")")
        return
    }
    defer { _ = OpenProjects.shared.close(project) }
    var state = TimelineState()
    state.mainMagnet = false
    // On V1 the whole file; on V2 (hidden, so the timeline's picture is V1's) a clip that uses only the unreadable part.
    let clip = EditClip(sourceURL: damaged, sourceStart: 0, sourceDuration: 24, timelineStart: 0, info: info)
    let lost = EditClip(sourceURL: damaged, sourceStart: 10, sourceDuration: 10, timelineStart: 0, info: info)
    state.mainClips = [clip]
    state.overlayTracks = [EditLane(clips: [lost], isHidden: true)]
    project.restoreTimeline(state)
    let ids = AIShortIDs(state: project.state)
    let context = AICallContext(session: "unread", client: "NeuralEngineCheck", project: project.shortID, stopsWith: project.shortID)
    func look(_ arguments: JSONValue) async -> JSONValue? {
        await timedCall(60) {
            try await AICallContext.$current.withValue(context) { try await AILookTool.look(AIToolArguments(arguments), project) }
        }.0?.payload
    }
    func counts(_ payload: JSONValue?, described: Double, of: Double, notRead: Double, _ what: String, line: Int = #line) {
        let coverage = payload?["vision_coverage"]
        checkEqual(coverage?["described"]?.doubleValue, described, "\(what): frames Vision described", line: line)
        checkEqual(coverage?["of"]?.doubleValue, of, "\(what): of all the frames asked for", line: line)
        checkEqual(coverage?["not_read"]?.doubleValue, notRead, "\(what): the ones SkyCut couldn't read, counted apart", line: line)
    }

    // text_scan: 12 frames over 24 s; the first 3 can be read.
    let scan = await look(["text_scan": true, "clip_id": .string(ids.short(clip.id))])
    counts(scan, described: 3, of: 12, notRead: 9, "text_scan")
    check(scan?["found"]?.stringValue?.hasPrefix("not checked") == true,
          "three frames of twelve say nothing about the whole: no \"no text stays on screen\" (\(scan?["found"]?.stringValue ?? "-"))")
    check(scan != nil && scan?["subtitle_overlaps"] == nil, "and nothing about subtitles: the project has none")
    AIVision.performer = { _, _ in
        var found = AIVision.Findings()
        found.texts = [AIVision.Text(string: "SKY STUDIO", box: CGRect(x: 0.05, y: 0.05, width: 0.2, height: 0.05))]
        return found
    }
    let marked = await look(["text_scan": true, "clip_id": .string(ids.short(clip.id))])
    check(marked?["fixed_text"]?.arrayValue?.count == 1 && marked?["found"]?.stringValue?.hasPrefix("not checked") == true,
          "text seen in the three stays, beside the word that other text may be there too (\(marked?["found"]?.stringValue ?? "-"))")
    // Three frames asked for (3, 5 and 7 s), two read, the same mark in both: too few sightings to call it text that stays, and no
    // ground for saying that none does.
    let short = await look(["text_scan": true, "file": .string(damaged.path), "source_in": 2, "source_out": 8])
    counts(short, described: 2, of: 3, notRead: 1, "a short text_scan")
    let none = short?["found"]?.stringValue ?? "-"
    check(none.hasPrefix("not checked in full") && none.contains("2 of 3") && !none.contains("No text"),
          "nothing found in two of three frames says how many it looked at, never \"no text stays on screen\" (\(none))")
    AIVision.performer = { _, _ in AIVision.Findings() }

    // A look at the timeline: moments the preview's composition couldn't read are never shown or described as black.
    let timeline = await look(["times": [1, 3, 12, 20], "image": false])
    counts(timeline, described: 2, of: 4, notRead: 2, "a timeline look")
    let moments = timeline?["frames"]?.arrayValue ?? []
    checkEqual(moments.compactMap { $0["time"]?.doubleValue }, [1, 3, 12, 20], "every moment asked for has its entry")
    check(moments.dropFirst(2).allSatisfy { $0["picture"]?.stringValue?.hasPrefix("not read") == true && $0["brightness"] == nil && $0["vision"] == nil },
          "the unread ones say so and nothing about a picture (\(moments.dropFirst(2)))")
    check(moments.allSatisfy { $0["on_screen"] != nil }, "what is on screen then comes from the timeline, read or not")

    // A look at the file: two moments whose data is there, three past where it was cut off.
    let file = await look(["file": .string(damaged.path), "times": [1, 3, 9, 12, 20], "image": false])
    let entries = file?["frames"]?.arrayValue ?? []
    checkEqual(entries.map { $0["picture"]?.stringValue?.hasPrefix("not read") == true }, [false, false, true, true, true],
               "a file look answers for every moment asked for, and the ones it couldn't read say so")
    counts(file, described: 2, of: 5, notRead: 3, "a file look")

    // Several files: the damaged one's middle (12 s) can't be read; the sound-only file asks for no picture.
    let files = await look(["files": [.string(whole.path), .string(damaged.path), .string(folder.appendingPathComponent("tone.m4a").path)], "image": false])
    counts(files, described: 1, of: 2, notRead: 1, "look files")

    // Shots: one whose middle frame couldn't be read keeps its times and says so.
    let cut = AIShotDetector.shots(cutTimes: [1, 2], from: 0, to: 3).enumerated().map { (number: $0.offset + 1, shot: $0.element) }
    var read = await AIFrameSampler.frames(ofVideo: whole, at: [0.5, 2.5], maxSide: 320, tolerance: 0.2)
    read.missed = [1.5]
    var seen = AIVisionCoverage()
    let (shots, labels) = try await AILookShots.entries(cut, clip: nil, read, budget: NeuralBudget(seconds: 10), coverage: &seen)
    check(shots.count == 3 && labels.count == 3 && shots[1]["start"]?.doubleValue == 1 && shots[1]["end"]?.doubleValue == 2, "every shot has its entry")
    check(shots[1]["picture"]?.stringValue?.hasPrefix("not read") == true && shots[1]["brightness"] == nil && shots[0]["picture"] == nil,
          "the one SkyCut couldn't look at says so, only it (\(shots))")
    counts(["vision_coverage": seen.json], described: 2, of: 3, notRead: 1, "shots")

    // Subject focus on the unreadable part: nothing was looked at, so nothing is "none found".
    let (samples, coverage) = await AIPictureProbe.subjectSamples(of: lost)
    check(samples.isEmpty && coverage.of == AIPictureProbe.subjectSampleCount(duration: 10), "subject focus asked for \(coverage.of) frames and read none")
    let focus = AIPictureProbe.json(nil, window: CGSize(width: 0.5, height: 1), followKeyframes: nil, coverage: coverage).stringValue ?? ""
    check(focus.hasPrefix("not checked") && focus.contains("could not read") && !focus.contains("Neural Engine busy"),
          "its focus line says it wasn't checked because the frames couldn't be read (\(focus))")

    // Black bars where one of the five sampled frames can be read: one frame says nothing (a dark one alone looks letterboxed).
    let edge = EditClip(sourceURL: damaged, sourceStart: 4, sourceDuration: 12.5, timelineStart: 0, info: info)
    let bars = await AIPictureProbe.blackBars(of: edge)
    check("\(bars)".contains("could read only 1 of the 5"), "one readable frame of five: can't tell, neither \"none\" nor a crop (\(bars))")

    // Four of the five read (the last, 6.75 s, isn't): "none" says how many frames it is from.
    let most = EditClip(sourceURL: damaged, sourceStart: 0, sourceDuration: 7.5, timelineStart: 0, info: info)
    let without = await AIPictureProbe.blackBars(of: most).json.stringValue ?? "-"
    check(without.hasPrefix("none") && without.contains("4 of the 5"), "no bars in the four read: said of those four (\(without))")

    // inspect_video on the timeline: unread pictures are a limitation, never a black picture.
    final class Inspected: @unchecked Sendable {
        var outcome: AIInspectionPicture.Outcome?
        var limitations: [String] = []
        var failure: String?
    }
    let inspected = Inspected(), start = ProcessInfo.processInfo.systemUptime
    let inspection = Task { @MainActor in
        do {
            inspected.outcome = try await AIInspectionPicture.inspect(
                project.state, style: project.state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle),
                scope: .init(ranges: [0...24], duration: 24), named: nil, file: nil, limitations: &inspected.limitations, token: ExportCancellationToken()
            )
        } catch { inspected.failure = "\(error)" }
    }
    _ = inspection
    check(await eventually(90) { inspected.outcome != nil || inspected.failure != nil }, "inspect_video's pictures end (\(inspected.failure ?? "no answer"))")
    checkEqual(inspected.outcome?.findings.filter { $0.kind == "black_frame" }.count, 0, "no black picture reported where none was read")
    let sampled = inspected.outcome?.sampled ?? [], all = AIInspection.sampleTimes(.init(ranges: [0...24], duration: 24), frame: project.state.frameRate.secondsPerFrame).times.count
    check(!sampled.isEmpty && sampled.allSatisfy { $0 < 7 }, "the sampled times it reports are the ones it read (\(sampled.count): \(sampled.suffix(2)))")
    check(inspected.limitations.contains { $0.contains("\(sampled.count) of the \(all) sampled pictures") },
          "it says how many of the pictures it looked for black in (\(inspected.limitations))")
    // Asked one by one, three moments in each batch of twelve would wait their 5 s before it gives up: 45 s and more.
    let took = ProcessInfo.processInfo.systemUptime - start
    print(String(format: "    (inspect_video's pictures over the damaged file: %.1f s)", took))
    check(took < 35, "its 36 unreadable moments don't wait one by one: the file that stalled once is asked on its own first (\(took) s)")
    // An export a tenth of a second shorter than its timeline (as much as is allowed): the last sample lies past its end, but the
    // scan has looked at every one of its frames.
    var scanned: [String] = []
    let export = try await AIInspectionPicture.inspect(
        project.state, style: project.state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle),
        scope: .init(ranges: [0...24.1], duration: 24.1), named: nil, file: whole, limitations: &scanned, token: ExportCancellationToken()
    )
    check(export.frameScan != nil, "the export's every frame was scanned (\(scanned))")
    check(!scanned.contains { $0.contains("not checked for black") }, "so nothing is said to be unchecked for black (\(scanned))")
    await neverAnswered(project, folder, info, look: look)
    await partlyScannedSubtitles(project, EditClip(sourceURL: damaged, sourceStart: 0, sourceDuration: 8, timelineStart: 0, info: info), look: look)
    await unopenedChecks(folder, project, info, context)
    check(await eventually(10) { NeuralWork.shared.counts().total == 0 }, "every slot is free again")
}

/// In place of macOS's image generator: a plain picture at once, except from `from` seconds on: never, and a cancel doesn't end it
/// either (as macOS's own did over media it couldn't read, 2026-12-19).
private final class StillGenerator: @unchecked Sendable {
    private let lock = NSLock()
    private let from: Double
    private var asked: [Double] = []
    private var cancels = 0
    private var waiting: [UnsafeContinuation<Void, Never>] = []

    init(from: Double) { self.from = from }

    var times: [Double] { lock.withLock { asked } }
    var cancelled: Int { lock.withLock { cancels } }

    func picture(at time: Double) async throws -> CGImage {
        lock.withLock { asked.append(time) }
        guard time >= from else {
            let context = CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
            context?.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
            guard let image = context?.makeImage() else { throw CancellationError() }
            return image
        }
        await withTaskCancellationHandler {
            await withUnsafeContinuation { continuation in lock.withLock { waiting.append(continuation) } }
        } onCancel: {
            lock.withLock { cancels += 1 }
        }
        throw CancellationError()
    }

    /// The check is over: whatever still waits returns.
    func letGo() { lock.withLock { waiting }.forEach { $0.resume() } }
}

/// A composed picture that never comes, over a file with nothing wrong with it: every count below follows from which moments the
/// stand-in answers, none from what this Mac's decoder does.
@MainActor private func neverAnswered(_ project: VideoEditProject, _ folder: URL, _ info: MediaInfo, look: (JSONValue) async -> JSONValue?) async {
    let saved = (AIFrameComposer.request, AIFrameComposer.momentWait)
    defer { (AIFrameComposer.request, AIFrameComposer.momentWait) = saved }
    let wait = 2.0
    AIFrameComposer.momentWait = wait
    // Six clips of 2 s, each from a file of its own: one a picture never came from is read on its own first from then on, which
    // would ask this Mac's decoder.
    var state = TimelineState()
    state.mainMagnet = false
    for index in 0 ..< 6 {
        let file = folder.appendingPathComponent("still-\(index).mp4")
        do { try FileManager.default.copyItem(at: folder.appendingPathComponent("shots.mp4"), to: file) } catch { check(false, "no copy of the file: \(error)") }
        state.mainClips.append(EditClip(sourceURL: file, sourceStart: 0, sourceDuration: 2, timelineStart: Double(index) * 2, info: info))
    }
    project.restoreTimeline(state)

    func ask(_ generator: StillGenerator, _ times: [Double]) async -> (JSONValue?, took: Double) {
        AIFrameComposer.request = { _, time in try await generator.picture(at: time.seconds) }
        let start = ProcessInfo.processInfo.systemUptime
        let answer = await look(["times": .array(times.map { .number($0) }), "image": false])
        return (answer, ProcessInfo.processInfo.systemUptime - start)
    }
    let last = StillGenerator(from: 10)
    let (one, took) = await ask(last, [1, 3, 11])
    checkEqual(last.times.map { Int($0.rounded()) }, [1, 3, 11], "the picture that never comes was asked for")
    checkEqual(last.cancelled, 1, "and given up")
    check(took >= wait && took < wait + 10, "after the time one moment has, by nothing else: it never answered (\(took) s)")
    checkEqual(one?["vision_coverage"]?["described"]?.doubleValue, 2, "the two that came are described")
    checkEqual(one?["vision_coverage"]?["of"]?.doubleValue, 3, "of the three asked for")
    checkEqual(one?["vision_coverage"]?["not_read"]?.doubleValue, 1, "and one couldn't be read")
    checkEqual(one?["frames"]?.arrayValue?.map { $0["picture"]?.stringValue?.hasPrefix("not read") == true }, [false, false, true], "that one")

    let rest = StillGenerator(from: 2)
    let (many, all) = await ask(rest, [1, 3, 5, 7, 9])
    checkEqual(rest.times.map { Int($0.rounded()) }, [1, 3, 5, 7], "with none coming any more, three are waited for and the others aren't asked for")
    check(all >= 3 * wait && all < 3 * wait + 15, "so a look waits three times, not once for every moment (\(all) s)")
    checkEqual(many?["vision_coverage"]?["described"]?.doubleValue, 1, "one described")
    checkEqual(many?["vision_coverage"]?["not_read"]?.doubleValue, 4, "four not read")
    last.letGo()
    rest.letGo()
}

/// text_scan of a clip whose fourth frame (7 s) couldn't be read, a mark in the bottom left corner of the other three: a subtitle
/// line over it is reported; that the lines stay clear of text isn't said.
@MainActor private func partlyScannedSubtitles(_ project: VideoEditProject, _ clip: EditClip, look: (JSONValue) async -> JSONValue?) async {
    AIVision.performer = { _, _ in
        var found = AIVision.Findings()
        found.texts = [AIVision.Text(string: "SKY STUDIO", box: CGRect(x: 0.02, y: 0.9, width: 0.2, height: 0.08))]
        return found
    }
    defer { AIVision.performer = { _, _ in AIVision.Findings() } }
    func scan(_ line: String) async -> JSONValue? {
        var state = TimelineState()
        state.mainMagnet = false
        state.mainClips = [clip]
        var lines = SubtitleDocumentModel(format: .srt)
        lines.cues = [SubtitleCue(id: UUID(), start: 1, end: 3, text: line)]
        state.subtitle = lines
        project.restoreTimeline(state)
        return await look(["text_scan": true, "clip_id": .string(AIShortIDs(state: project.state).short(clip.id))])
    }
    let over = await scan("A subtitle that runs all the way across the picture bottom")
    checkEqual(over?["vision_coverage"]?["described"]?.doubleValue, 3, "three of the four frames were described")
    checkEqual(over?["subtitle_overlaps"]?.arrayValue?.count, 1, "a line over the mark is reported, though one frame is missing")
    let clear = await scan("Short")
    let said = clear?["subtitle_overlaps"]?.stringValue ?? "-"
    check(said.hasPrefix("not checked in full") && said.contains("3 of 4") && clear?["subtitle_overlaps_hint"] == nil,
          "a line clear of it: no \"stay clear of the text\", text in the missing frame may be under it (\(said))")
}

/// Files macOS can't open at all: one that is gone (its clip plays as black in the preview) and one without its index yet.
@MainActor private func unopenedChecks(_ folder: URL, _ project: VideoEditProject, _ info: MediaInfo, _ context: AICallContext) async {
    let gone = folder.appendingPathComponent("gone.mp4"), whole = folder.appendingPathComponent("shots.mp4")
    let unfinished = folder.appendingPathComponent("unfinished.mp4")
    var state = TimelineState()
    state.mainMagnet = false
    let missing = EditClip(sourceURL: gone, sourceStart: 0, sourceDuration: 6, timelineStart: 0, info: info)
    let there = EditClip(sourceURL: whole, sourceStart: 0, sourceDuration: 6, timelineStart: 6, info: info)
    // Its file opens, and has only 24 s now: nothing is left of the part this clip uses.
    let shorter = EditClip(sourceURL: whole, sourceStart: 30, sourceDuration: 6, timelineStart: 12, info: info)
    // A motion whose movie is there and can't be opened.
    var motion = EditClip(sourceURL: unfinished, sourceStart: 0, sourceDuration: 6, timelineStart: 18, info: info)
    motion.webMotion = WebMotionClipRecord(page: "<html></html>", duration: 6, fps: 30)
    state.mainClips = [missing, there, shorter, motion]
    project.restoreTimeline(state)
    let ids = AIShortIDs(state: project.state)
    func look(_ arguments: JSONValue) async -> Result<JSONValue, Error> {
        do {
            return .success(try await AICallContext.$current.withValue(context) { try await AILookTool.look(AIToolArguments(arguments), project) }.payload)
        } catch { return .failure(error) }
    }
    func refusal(_ result: Result<JSONValue, Error>) -> String {
        if case .failure(let error) = result { return (error as? AIToolError)?.message ?? "\(error)" }
        return "answered"
    }
    let timeline = try? await look(["times": [2, 8, 14, 20], "image": false]).get()
    checkEqual(timeline?["clips_without_picture"]?["clips"]?.arrayValue?.compactMap(\.stringValue), [missing, shorter, motion].map { ids.short($0.id) },
               "a timeline look names the clip whose file is gone, the one whose file ends before its part and the motion whose movie can't be "
                   + "opened, so their black isn't taken for the film's")
    check(timeline?["motions_without_picture"] == nil, "that motion's movie isn't missing")
    let fine = try? await look(["times": [8], "image": false]).get()
    check(fine != nil && fine?["clips_without_picture"] == nil, "and says nothing of it at a moment without that clip")
    var limitations: [String] = []
    let outcome = try? await AIInspectionPicture.inspect(
        project.state, style: project.state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle),
        scope: .init(ranges: [0...24], duration: 24), named: nil, file: nil, limitations: &limitations, token: ExportCancellationToken()
    )
    checkEqual(outcome?.findings.filter { $0.kind == "black_frame" }.count, 0, "inspect_video doesn't call their black a black picture")
    let unseen = [missing, shorter, motion].map { ids.short($0.id) }
    check(limitations.contains { line in unseen.allSatisfy(line.contains) && !line.contains(ids.short(there.id)) && line.contains("could not put") },
          "it names each of the three it couldn't put in, without guessing why (\(limitations))")
    check("\(timeline?["clips_without_picture"]?["note"]?.stringValue ?? "")".range(of: "drive|moved|opened|shorter", options: .regularExpression) == nil,
          "nor does a look")

    // Above footage that is there and bright: no black anywhere, and still it isn't the film (CXNE4 finding 4).
    var overlay = EditClip(sourceURL: gone, sourceStart: 0, sourceDuration: 2, timelineStart: 2, info: info)
    overlay.stillImageURL = folder.appendingPathComponent("logo.png")   // a picture: nothing else asks about its file
    var layered = TimelineState()
    layered.mainMagnet = false
    layered.mainClips = [EditClip(sourceURL: whole, sourceStart: 0, sourceDuration: 6, timelineStart: 0, info: info)]
    layered.overlayTracks = [EditLane(clips: [overlay])]
    project.restoreTimeline(layered)
    var above: [String] = []
    let bright = try? await AIInspectionPicture.inspect(
        project.state, style: project.state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle),
        scope: .init(ranges: [0...6], duration: 6), named: nil, file: nil, limitations: &above, token: ExportCancellationToken()
    )
    let overlayID = AIShortIDs(state: project.state).short(overlay.id)
    check(bright?.findings.contains { $0.kind == "black_frame" } == false, "a clip left out above good footage leaves no black picture")
    check(above.count == 1 && above[0].contains(overlayID), "inspect_video says which clip is missing from the picture all the same (\(above))")
    let layer = try? await look(["times": [3], "image": false]).get()
    checkEqual(layer?["clips_without_picture"]?["clips"]?.arrayValue?.compactMap(\.stringValue), [overlayID], "and so does a look")

    let file = refusal(await look(["file": .string(unfinished.path), "image": false]))
    check(file.contains("could not read pictures") && !file.contains("has no picture"), "a file without its index yet wasn't read, it isn't one without a picture (\(file))")
    let scan = refusal(await look(["text_scan": true, "file": .string(unfinished.path)]))
    check(scan.contains("could not read pictures"), "nor one with nothing to scan (\(scan))")
    let shots = refusal(await look(["shots": true, "file": .string(unfinished.path), "image": false]))
    check(shots.contains("could not read pictures"), "nor one with no shots (\(shots))")
    let files = try? await look(["files": [.string(whole.path), .string(unfinished.path)], "image": false]).get()
    checkEqual(files?["vision_coverage"]?["not_read"]?.doubleValue, 1, "among several files it counts as not read")
    check(files?["files"]?.arrayValue?.last?["note"]?.stringValue?.contains("could not read pictures") == true, "and isn't called sound only")
}
