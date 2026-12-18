import CoreGraphics
import Foundation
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
}
