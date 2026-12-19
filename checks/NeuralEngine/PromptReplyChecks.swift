import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// The bug's regression guard, part two (plan 9): with Vision and the sound classifier never answering, a look, a shots look,
// text_scan, subject focus and listen describe each answer within their (shortened) budgets with coverage, and an edit queued
// behind the shots look lands before it answers. Reverse test: take the deadline out of NeuralWork and this group goes red (the
// calls never answer). Each scenario starts with every slot free and proves that its own hung call really started: an answer from
// a slot an earlier scenario still holds would say nothing about its deadline (CXNE2 finding 11). Real App objects on a real
// background project; the clip is synthetic (24 one-second test patterns with a tone).

/// A call's answer, if it came within `seconds` (real time), and how long it took. The call goes on after a timeout.
@MainActor func timedCall(_ seconds: Double, _ work: @escaping @MainActor () async throws -> AIToolResult) async -> (AIToolResult?, Double) {
    final class Box: @unchecked Sendable {
        var result: AIToolResult?
        var failure: String?
        var done = false
    }
    let box = Box()
    let start = ProcessInfo.processInfo.systemUptime
    Task { @MainActor in
        do { box.result = try await work() } catch { box.failure = "\(error)" }
        box.done = true
    }
    _ = await eventually(seconds) { box.done }
    if let failure = box.failure { check(false, "the call failed: \(failure)") }
    return (box.done ? box.result : nil, ProcessInfo.processInfo.systemUptime - start)
}

/// One scenario with fresh capacity: every slot free and nothing waiting at its start; its Vision and classifier never answer
/// until it ends; at least one of them started in it, and every slot is free again once they return.
@MainActor private func scenario(_ name: String, _ body: @MainActor (Gate) async throws -> Void) async rethrows {
    check(await eventually(10) { NeuralWork.shared.counts().total == 0 }, "\(name): starts with every slot free")
    check(NeuralEngineLedger.shared.waitingKinds.isEmpty, "\(name): and no kind waiting")
    let gate = Gate()
    AIVision.performer = { _, _ in gate.pass(); return AIVision.Findings() }
    AIListenSourceSound.classifier = { _, _ in gate.pass(); return [] }
    try await body(gate)
    check(gate.started >= 1, "\(name): its own call started and hung, so its deadline answered it, not a slot held before")
    gate.open()
    check(await eventually(10) { NeuralWork.shared.counts().total == 0 }, "\(name): once it returns, every slot is free")
}

@MainActor func runPromptReplyChecks(_ folder: URL) async throws {
    group("prompt replies: Vision and the classifier never answer; every call answers in its budget with coverage (reverse: no deadline)")
    let saved = (AIVision.performer, AIListenSourceSound.classifier, NeuralBudget.look, NeuralBudget.subjectFocus, NeuralBudget.words,
                 NeuralEngineState.Kind.softDeadlines)
    NeuralBudget.look = 3
    NeuralBudget.subjectFocus = 2
    NeuralBudget.words = 3
    NeuralEngineState.Kind.softDeadlines[.classifier] = 3
    defer {
        (AIVision.performer, AIListenSourceSound.classifier, NeuralBudget.look, NeuralBudget.subjectFocus, NeuralBudget.words,
         NeuralEngineState.Kind.softDeadlines) = saved
    }

    let source = folder.appendingPathComponent("shots.mp4")
    let info = try await MediaProbe.probe(url: source, ffmpeg: nil).get()
    guard let project = OpenProjects.shared.newProject(savingAs: folder.appendingPathComponent("prompt.skycut"), placement: .background) else {
        check(false, "could not make a background project: \(OpenProjects.shared.failure ?? "?")")
        return
    }
    defer { _ = OpenProjects.shared.close(project) }
    var state = TimelineState()
    state.mainMagnet = false
    let clip = EditClip(sourceURL: source, sourceStart: 0, sourceDuration: info.duration, timelineStart: 0, info: info)
    state.mainClips.append(clip)
    var lines = SubtitleDocumentModel(format: .srt)
    lines.cues = [SubtitleCue(id: UUID(), start: 1, end: 3, text: "A line of the project's")]
    state.subtitle = lines
    project.restoreTimeline(state)
    let clipID = AIShortIDs(state: project.state).short(clip.id)
    let context = AICallContext(session: "neural", client: "NeuralEngineCheck", project: project.shortID, stopsWith: project.shortID)

    // A timeline look at 12 moments: its frames are composed (a few seconds), then Vision gets 3 s in all.
    await scenario("a 12-frame look") { _ in
        let times: JSONValue = .array((0..<12).map { .number(1 + Double($0) * 1.8) })
        let (look, seconds) = await timedCall(40) {
            try await AICallContext.$current.withValue(context) { try await AILookTool.look(AIToolArguments(["times": times, "image": false]), project) }
        }
        check(look != nil, "a 12-frame look answers although Vision never does (\(seconds) s)")
        let coverage = look?.payload["vision_coverage"]
        checkEqual(coverage?["described"]?.doubleValue, 0, "the look says Vision described none of its frames")
        checkEqual(coverage?["of"]?.doubleValue, 12, "of 12")
        check(coverage?["why"]?.stringValue?.isEmpty == false, "and why (\(coverage?["why"]?.stringValue ?? "-"))")
        let frames = look?.payload["frames"]?.arrayValue ?? []
        check(frames.count == 12 && frames.allSatisfy { $0["vision"]?.stringValue?.hasPrefix("not checked") == true && $0["brightness"] != nil },
              "every frame says not checked and keeps SkyCut's own measures")
    }

    try await scenario("a shots look with an edit behind it") { _ in try await shotsAndEdit(project, clipID, context) }

    // text_scan: no negative conclusion from frames nobody described.
    await scenario("a text_scan") { _ in
        let (scan, seconds) = await timedCall(40) {
            try await AICallContext.$current.withValue(context) {
                try await AILookTool.look(AIToolArguments(["text_scan": true, "clip_id": .string(clipID)]), project)
            }
        }
        check(scan != nil, "a text_scan answers although Vision never does (\(seconds) s)")
        check(scan?.payload["found"]?.stringValue?.hasPrefix("not checked") == true,
              "it doesn't claim no text stays on screen (\(scan?.payload["found"]?.stringValue ?? "-"))")
        check(scan?.payload["subtitle_overlaps"]?.stringValue?.hasPrefix("not checked") == true, "nor any subtitle-overlap conclusion")
    }

    // Subject focus inside an edit: 2 s for all its frames, then the centre, said as the Neural Engine being busy.
    await scenario("subject focus") { _ in
        let start = ProcessInfo.processInfo.systemUptime
        let (samples, coverage) = await AIPictureProbe.subjectSamples(of: clip)
        let seconds = ProcessInfo.processInfo.systemUptime - start
        check(samples.isEmpty && coverage.described == 0 && coverage.of > 0, "subject focus got no frames described (\(coverage.of) asked)")
        check(seconds >= 1.9, "it waited its own budget (\(seconds) s), not an answer about someone else's slot")
        check(seconds < 15, "and answered within it plus decoding")
        let line = AIPictureProbe.json(nil, window: CGSize(width: 0.5, height: 1), followKeyframes: nil, coverage: coverage)
        check(line.stringValue?.contains("Neural Engine busy") == true && line.stringValue?.contains("centre") == true,
              "its focus line says the Neural Engine was busy and it centred (\(line))")
    }
    focusLines()

    // listen describe: SkyCut's traits always; the classifier's call answers by its 3 s deadline; the job ends and frees the lane.
    await scenario("listen describe") { _ in
        let describe: JSONValue = ["describe": true, "clip_id": .string(clipID), "to": 9]
        let (heard, seconds) = await timedCall(40) {
            try await AICallContext.$current.withValue(context) {
                try await AIListenSourceSound.listen(AIToolArguments(describe), project, from: nil, to: 9)
            }
        }
        check(heard != nil, "listen describe answers although the classifier never does (\(seconds) s)")
        check(heard?.payload["coverage"]?["labels"]?.stringValue?.hasPrefix("not_checked") == true,
              "labels: not checked, with why (\(heard?.payload["coverage"]?["labels"]?.stringValue ?? "-"))")
        check(heard?.payload["windows"]?.arrayValue?.isEmpty == false, "SkyCut's own traits are there")
        check(heard != nil && heard?.payload["job_id"] == nil, "it ended within the inline wait, not as a job still running")
        // The lane, with the classifier still hung: the next describe isn't queued behind the first.
        let (again, _) = await timedCall(40) {
            try await AICallContext.$current.withValue(context) {
                try await AIListenSourceSound.listen(AIToolArguments(describe), project, from: nil, to: 9)
            }
        }
        check(again != nil, "the next describe answers too")
        check(again != nil && again?.payload["status"]?.stringValue != "queued", "the mix lane is free for it")
    }
}

/// A shots look in the project's line and an edit queued behind it: the edit lands while the look still waits for Vision.
@MainActor private func shotsAndEdit(_ project: VideoEditProject, _ clipID: String, _ context: AICallContext) async throws {
    let lines = AICallLines()
    let savedWait = AILookCall.answerWithin
    AILookCall.answerWithin = 60
    defer { AILookCall.answerWithin = savedWait }
    let shotsPlace = lines.join(["project:" + project.shortID], tool: "look", session: "neural", client: "NeuralEngineCheck")
    final class Marks: @unchecked Sendable {
        var look: Double?
        var edit: Double?
        var failure: String?
        var answer: AIToolRouter.Answer?
    }
    let marks = Marks()
    let start = ProcessInfo.processInfo.systemUptime
    Task { @MainActor in
        let answer = await AILookCall.run(shotsPlace, in: lines, begin: { true }) { begin in
            guard begin() else { return AIToolRouter.Answer(result: MCPBridge.textResult("not started", isError: true)) }
            do {
                let result = try await AICallContext.$current.withValue(context) {
                    try await AILookTool.look(AIToolArguments(["shots": true, "clip_id": .string(clipID), "image": false]), project)
                }
                return AIToolRouter.Answer(result: result.json)
            } catch {
                return AIToolRouter.Answer(result: MCPBridge.textResult("\(error)", isError: true))
            }
        }
        marks.look = ProcessInfo.processInfo.systemUptime - start
        marks.answer = answer
    }
    let editPlace = lines.join(["project:" + project.shortID], tool: "edit_clip", session: "neural", client: "NeuralEngineCheck")
    let before = project.state.mainClips[0].speed
    Task { @MainActor in
        await lines.waitForTurn(editPlace)
        do {
            let plan = try await AIClipTools.plan(AIToolArguments(["clip_id": .string(clipID), "speed": 2]), project)
            _ = try AIClipTools.apply(plan, project)
        } catch {
            marks.failure = "\(error)"
        }
        editPlace.letGo()
        marks.edit = ProcessInfo.processInfo.systemUptime - start
    }
    _ = await eventually(60) { marks.look != nil && marks.edit != nil }
    checkEqual(marks.failure, nil, "the edit queued behind a shots look succeeds")
    checkEqual(before, 1, "the clip played at its own speed before it")
    checkEqual(project.state.mainClips.first?.speed, 2, "and at the edit's speed after it")
    check(marks.edit != nil && marks.look != nil && marks.edit! < marks.look!,
          "it lands before the look answers (edit \(marks.edit ?? -1) s, look \(marks.look ?? -1) s)")
    let payload = marks.answer.map { AILookCall.split($0.result).payload }
    let coverage = payload?["vision_coverage"]
    checkEqual(coverage?["described"]?.doubleValue, 0, "the shots look says Vision described none of its shots")
    check((coverage?["of"]?.doubleValue ?? 0) >= 12, "of all its shots (\(coverage?["of"]?.doubleValue ?? 0))")
}

/// The focus line's words for coverage that isn't complete.
private func focusLines() {
    let window = CGSize(width: 0.5, height: 1)
    var some = AIVisionCoverage()
    some.count(.described(AIVision.Findings()))
    some.count(.notChecked("late"))
    let partial = AIPictureProbe.json(nil, window: window, followKeyframes: nil, coverage: some)
    check(partial.stringValue?.contains("none found in the 1 of 2 frames") == true && partial.stringValue?.contains("centre") == true,
          "with some frames described and nothing found: none found in those, the rest not checked, centred (\(partial))")
    var failing = AIVisionCoverage()
    failing.count(.notChecked("it failed (bad image)"))
    let errored = AIPictureProbe.json(nil, window: window, followKeyframes: nil, coverage: failing)
    check(errored.stringValue?.contains("Neural Engine busy") == false && errored.stringValue?.contains("it failed") == true,
          "Vision's own error is never called a busy Neural Engine (\(errored))")
}
