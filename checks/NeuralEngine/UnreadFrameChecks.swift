import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Frames SkyCut couldn't read (docs/bugfixes/2026-12-19-looks-drop-unread-frames.md): every look counts the moments asked for, says
// which ones it couldn't read (apart from the ones Vision didn't check) and concludes nothing from them. A real file that is
// damaged after its first seconds (its last three quarters cut off, so macOS opens it and can't decode what is missing) goes
// through the real tools; Vision is a stand-in that answers at once and sees nothing, so any "nothing there" comes from SkyCut.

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
    check(scan?["subtitle_overlaps"]?.stringValue?.hasPrefix("not checked") == true, "nor any subtitle-overlap conclusion")
    AIVision.performer = { _, _ in
        var found = AIVision.Findings()
        found.texts = [AIVision.Text(string: "SKY STUDIO", box: CGRect(x: 0.05, y: 0.05, width: 0.2, height: 0.05))]
        return found
    }
    let marked = await look(["text_scan": true, "clip_id": .string(ids.short(clip.id))])
    check(marked?["fixed_text"]?.arrayValue?.count == 1 && marked?["found"]?.stringValue?.hasPrefix("not checked") == true,
          "text seen in the three stays, beside the word that other text may be there too (\(marked?["found"]?.stringValue ?? "-"))")
    AIVision.performer = { _, _ in AIVision.Findings() }

    // A look at the timeline: moments the preview's composition couldn't read are never shown or described as black.
    let timeline = await look(["times": [1, 3, 12, 20], "image": false])
    counts(timeline, described: 2, of: 4, notRead: 2, "a timeline look")
    let moments = timeline?["frames"]?.arrayValue ?? []
    checkEqual(moments.compactMap { $0["time"]?.doubleValue }, [1, 3, 12, 20], "every moment asked for has its entry")
    check(moments.dropFirst(2).allSatisfy { $0["picture"]?.stringValue?.hasPrefix("not read") == true && $0["brightness"] == nil && $0["vision"] == nil },
          "the unread ones say so and nothing about a picture (\(moments.dropFirst(2)))")
    check(moments.allSatisfy { $0["on_screen"] != nil }, "what is on screen then comes from the timeline, read or not")

    // A look at the file: 6 moments, the first 1 or 2 readable.
    let file = await look(["file": .string(damaged.path), "count": 6, "image": false])
    let entries = file?["frames"]?.arrayValue ?? []
    checkEqual(entries.count, 6, "a file look answers for all 6 moments asked for")
    check(entries.last?["picture"]?.stringValue?.hasPrefix("not read") == true, "the ones it couldn't read say so")
    counts(file, described: file?["vision_coverage"]?["described"]?.doubleValue ?? -1, of: 6,
           notRead: 6 - (file?["vision_coverage"]?["described"]?.doubleValue ?? 0), "a file look")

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
    check(inspected.limitations.contains { $0.contains("unreadable") }, "some pictures were unreadable, and it says so (\(inspected.limitations))")
    // Asked one by one, three moments in each batch of twelve would wait their 5 s before it gives up: 45 s and more.
    let took = ProcessInfo.processInfo.systemUptime - start
    print(String(format: "    (inspect_video's pictures over the damaged file: %.1f s)", took))
    check(took < 35, "its 36 unreadable moments don't wait one by one: the file that stalled once is asked on its own first (\(took) s)")
    await unopenedChecks(folder, project, info, context)
    check(await eventually(10) { NeuralWork.shared.counts().total == 0 }, "every slot is free again")
}

/// Files macOS can't open at all: one that is gone (its clip plays as black in the preview) and one without its index yet.
@MainActor private func unopenedChecks(_ folder: URL, _ project: VideoEditProject, _ info: MediaInfo, _ context: AICallContext) async {
    let gone = folder.appendingPathComponent("gone.mp4"), whole = folder.appendingPathComponent("shots.mp4")
    let unfinished = folder.appendingPathComponent("unfinished.mp4")
    var state = TimelineState()
    state.mainMagnet = false
    let missing = EditClip(sourceURL: gone, sourceStart: 0, sourceDuration: 6, timelineStart: 0, info: info)
    let there = EditClip(sourceURL: whole, sourceStart: 0, sourceDuration: 6, timelineStart: 6, info: info)
    state.mainClips = [missing, there]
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
    let timeline = try? await look(["times": [2, 8], "image": false]).get()
    checkEqual(timeline?["clips_without_picture"]?["clips"]?.arrayValue?.compactMap(\.stringValue), [ids.short(missing.id)],
               "a timeline look names the clip whose file is gone, so its black isn't taken for the film's")
    let fine = try? await look(["times": [8], "image": false]).get()
    check(fine != nil && fine?["clips_without_picture"] == nil, "and says nothing of it at a moment without that clip")
    var limitations: [String] = []
    let outcome = try? await AIInspectionPicture.inspect(
        project.state, style: project.state.subtitleStyle(appWide: EncodeQueue.burnIn.burnInStyle),
        scope: .init(ranges: [0...12], duration: 12), named: nil, file: nil, limitations: &limitations, token: ExportCancellationToken()
    )
    checkEqual(outcome?.findings.filter { $0.kind == "black_frame" }.count, 0, "inspect_video doesn't call the missing file's black a black picture")
    check(limitations.contains { $0.contains("can't be opened") }, "and says why (\(limitations))")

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
