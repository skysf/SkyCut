import Foundation
import SrtFlowWebMotionKit

// WebGPU in the page clock (docs/plans/2026-12-18-code-shots.md, sections 8.2 and 8.5): the OffscreenCanvas pattern draws
// the right picture on every frame, frame 0 included, also when the page doesn't await its own GPU work (the clock awaits
// every queue); a visible WebGPU canvas is a page error naming the pattern; every frame is drawn twice (in order, then
// last first on another page instance) and two renders are identical; alpha comes through. Without an adapter this group
// fails, unless the runner says it has none (`SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1`): then it says how many checks didn't run.

enum GPUChecks {
    static func run() async {
        section("WebGPU in the page clock")
        guard let capability = try? await WebMotionRenderer.calibrate() else {
            return check(false, "the calibration run reports what this Mac can draw with")
        }
        SecureChecks.admit(capability)
        guard capability.webgpu.available else {
            let why = capability.webgpu.why ?? "no reason given"
            if ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_EXPECT_NO_GPU"] == "1" {
                print("  ! gpu: 12 checks not run: this runner has no WebGPU (\(why)); SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 says so")
                return
            }
            return check(false, "WebGPU draws on this Mac (set SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 only on a runner without it): \(why)")
        }
        check(capability.webgpu.adapter?.isEmpty == false, "the adapter has an identity for the key: \(capability.webgpu.adapter ?? "none")")
        await pattern(awaitsWork: true)
        await pattern(awaitsWork: false)
        await lateCompletion()
        await visibleCanvas()
        await alpha()
    }

    /// 24 frames at 24 fps; frame k is (r: k/24, b: 1). Every frame is drawn a second time (samples = frames).
    private static func pattern(awaitsWork: Bool) async {
        let label = awaitsWork ? "awaiting its own work" : "leaving the wait to the clock"
        var first = SecureChecks.job(GPUPages.ladder(awaitsWork: awaitsWork), name: "gpu-\(awaitsWork)", method: "webgpu", samples: 24)
        first.format = .prores4444
        var second = first
        second.output = Fixture.folder.appendingPathComponent("gpu-\(awaitsWork)-again.mov")
        let a = await render(first), b = await render(second)
        guard let one = a.render, let two = b.render else {
            return check(false, "a WebGPU page \(label) is accepted: \(a.summary) / \(b.summary)")
        }
        check(one.result.method == "webgpu" && one.result.check(.sameTwice)?.detail.hasPrefix("24 frames") == true,
              "a WebGPU page \(label): every one of its 24 frames was drawn twice and came out identical")
        check(one.result.frameHashes == two.result.frameHashes, "…and two renders are identical, frame for frame")
        let frames = await MovieFrames.decode(one.file, frames: Set(0..<24))
        let wrong = (0..<24).filter { index in
            guard let pixel = frames[index]?.pixel(x: 64, y: 64) else { return true }
            return abs(pixel.r - Int((Double(index) / 24 * 255).rounded())) > 2 || pixel.b < 253 || pixel.g > 2 || pixel.a < 253
        }
        check(wrong.isEmpty, "…each frame shows its own time, frame 0 included (wrong: \(wrong))")
    }

    /// Codex CXSHOTS3 B6: the pixels above stay right without the clock's wait (this WebKit's transferToImageBitmap waits for the
    /// GPU work itself), so the wait is proven with work that completes late on purpose (`SRTFLOW_WEB_MOTION_TEST_GPU=pending`:
    /// 300 ms of real time) and a page that copies only in its own completion callback: every frame is right only when the clock
    /// stays suspended until the completion resolves. 12 frames at 12 fps, each drawn twice.
    private static func lateCompletion() async {
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_GPU", "pending")
        defer { Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_GPU", nil) }
        var job = SecureChecks.job(GPUPages.ladder(copiesWhenDone: true), name: "gpu-late", method: "webgpu", fps: 12, samples: 12)
        job.format = .prores4444
        let run = await render(job)
        guard let movie = run.render else {
            return check(false, "a WebGPU page whose work completes late is accepted (the clock waits for it): \(run.summary)")
        }
        let frames = await MovieFrames.decode(movie.file, frames: Set(0..<12))
        let wrong = (0..<12).filter { index in
            guard let pixel = frames[index]?.pixel(x: 64, y: 64) else { return true }
            return abs(pixel.r - Int((Double(index) / 12 * 255).rounded())) > 2 || pixel.b < 253 || pixel.a < 253
        }
        check(wrong.isEmpty, "…and the clock stayed suspended until each frame's late completion resolved: every frame was copied "
            + "before it was captured (wrong: \(wrong))")
    }

    private static func visibleCanvas() async {
        let run = await render(SecureChecks.job(GPUPages.visibleCanvas, name: "gpu-visible", method: "webgpu"))
        check(run.rejected?.failure?.check == .noPageErrors && run.rejected?.failure?.message.contains("OffscreenCanvas") == true,
              "a visible canvas asked for WebGPU is a page error naming the pattern: \(run.rejected?.failure?.message ?? run.summary)")
        let transferred = await render(SecureChecks.job(GPUPages.transferredCanvas, name: "gpu-transferred", method: "webgpu"))
        check(transferred.rejected?.failure?.message.contains("handed to an OffscreenCanvas") == true,
              "…also when it was handed to an OffscreenCanvas: \(transferred.rejected?.failure?.message ?? transferred.summary)")
        let destroyed = await render(SecureChecks.job(GPUPages.destroysItsDevice, name: "gpu-destroyed", method: "webgpu"))
        check(destroyed.rejected?.failure?.check == .noPageErrors && destroyed.rejected?.failure?.message.contains("destroyed its own") == true,
              "a page that destroys its own device makes a page error, not a step-down: \(destroyed.rejected?.failure?.message ?? destroyed.summary)")
    }

    private static func alpha() async {
        let run = await render(SecureChecks.job(GPUPages.ladder(alpha: 0.5), name: "gpu-alpha", method: "webgpu"))
        guard let movie = run.render else { return check(false, "a translucent WebGPU page is accepted: \(run.summary)") }
        let frame = await MovieFrames.decode(movie.file, frames: [12])[12]
        let pixel = frame?.pixel(x: 64, y: 64)
        check(movie.result.movie?.format == .prores4444 && movie.result.transparent
                && pixel.map { abs($0.a - 128) <= 2 && abs($0.b - $0.a) <= 2 } == true,
              "a translucent WebGPU frame keeps its alpha (ProRes 4444): \(pixel.map { "\($0)" } ?? "no frame")")
    }
}
