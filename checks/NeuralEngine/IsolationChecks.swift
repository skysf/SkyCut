import CoreGraphics
import Foundation
import SrtFlowCore
@testable import SrtFlow

// The bug's regression guard, part one (plan 9; docs/bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md):
// Vision that never answers holds only its own slots, through the production path (AIVision.analyze), and work on
// MediaReadQueue.analysis still finishes. Reverse test: put AIVision.analyze back on `analysis` and this group goes red (its two
// hung calls fill the queue's two lines and the job never runs).

/// A small frame for Vision (never really looked at: the performer is replaced).
func neuralTestImage() -> CGImage {
    let context = CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
    return context.makeImage()!
}

final class VisionAnswerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [AIVision.Answer] = []
    var count: Int { lock.withLock { answers.count } }
    var described: Int { lock.withLock { answers.filter { $0.findings != nil }.count } }
    func add(_ answer: AIVision.Answer) { lock.withLock { answers.append(answer) } }
}

func runIsolationChecks() async {
    group("isolation: two hung Vision calls hold only their own slots; a job on analysis still finishes (reverse: Vision on analysis)")
    let gate = Gate()
    let saved = AIVision.performer
    AIVision.performer = { _, _ in gate.pass(); return AIVision.Findings() }
    let image = neuralTestImage()
    let box = VisionAnswerBox()
    for _ in 0..<2 {
        Task.detached { box.add(await AIVision.analyze(image, .subject, budget: NeuralBudget(seconds: 30))) }
    }
    check(await eventually(5) { gate.started == 2 }, "two Vision calls are hanging in the framework (\(gate.started))")
    let job = Task.detached { await MediaReadQueue.run(on: MediaReadQueue.analysis) { 42 } }
    let finished = await BoundedReply.within(5) { await job.value }
    checkEqual(finished, 42, "a job on MediaReadQueue.analysis finishes while they hang")
    gate.open()
    check(await eventually(5) { box.count == 2 }, "both calls answer once Vision returns")
    checkEqual(box.described, 2, "with their findings")
    AIVision.performer = saved
    check(await eventually(5) { NeuralWork.shared.counts().total == 0 }, "and every slot is free again")

    group("isolation: a bounded step whose caller was answered is cancelled, so it can let go of what it holds")
    let told = Flag()
    let none: Int? = await BoundedReply.within(0.2) {
        await withTaskCancellationHandler {
            try? await Task.sleep(for: .seconds(20))
            return 1
        } onCancel: { told.set() }
    }
    checkEqual(none, nil, "its caller is answered at the bound")
    check(await eventually(2) { told.isSet }, "and the step itself is cancelled then, not left running")
}

/// listen's words (CXNE2 finding 6): their sound is read on lines of their own, and a step given up on keeps only its line.
func runWordsLaneChecks(_ folder: URL) async {
    group("isolation: reads for listen's words that stall hold only their own two lines; an abandoned one writes nothing later")
    let stalled = Gate()
    for _ in 0..<2 { MediaReadQueue.words.addOperation { stalled.pass() } }
    check(await eventually(5) { stalled.started == 2 }, "two reads stalled in the framework hold both lines")
    let job = await BoundedReply.within(5) { await MediaReadQueue.run(on: MediaReadQueue.analysis) { 42 } }
    checkEqual(job, 42, "a job on analysis finishes while they hang")
    let output = folder.appendingPathComponent("words", isDirectory: true), source = folder.appendingPathComponent("shots.mp4")
    try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let ended = Flag()
    let written: URL?? = await BoundedReply.within(0.5) { () -> URL? in
        defer { ended.set() }
        return try? await QueuedAudioWindow.extract(assetURL: source, range: SourceRange(start: 0, end: 3), into: output, on: MediaReadQueue.words)
    }
    check(written == nil, "a third one's caller is answered at its bound")
    check(!ended.isSet, "while the read itself waits for a line")
    stalled.open()
    check(await eventually(5) { ended.isSet }, "once a line frees, the abandoned read ends")
    checkEqual((try? FileManager.default.contentsOfDirectory(atPath: output.path))?.count, 0, "without reading or writing anything")
}
