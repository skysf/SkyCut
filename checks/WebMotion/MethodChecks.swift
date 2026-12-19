import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// The ladder (docs/plans/2026-12-18-code-shots.md, section 8.3): a page names its methods, SkyCut chooses one from what
// this Mac can draw with and sends it, the page reads it as MOTION_RENDER.method; a page without the tag sees none; a method
// the tag doesn't name is refused. A lost device, an out-of-memory error and a lost WebGL context (injected through their
// real events) are capability failures with their kind and why, never page errors, and the next method renders in a new
// run after the helper and its WebKit processes are gone. WebGPU switched off (macOS 15's case, simulated) leaves WebGL2.

enum MethodChecks {
    static let ladder: [MotionMethod] = [.webgpu, .webgl2, .canvas2d]

    static func run() async {
        section("The ladder of methods")
        guard let capability = try? await WebMotionRenderer.calibrate() else {
            return check(false, "the calibration run reports what this Mac can draw with")
        }
        SecureChecks.admit(capability)
        let available = Set(ladder.filter { $0 == .webgpu ? capability.webgpu.available : $0 == .webgl2 ? capability.webgl2.available : true })
        check(MotionMethods.declared(in: GPUPages.ladder()) == .methods(ladder), "the page's tag names webgpu, webgl2 and 2d, best first")
        check(MotionMethods.choose(ladder, available: available) == (capability.webgpu.available ? .webgpu : .webgl2),
              "SkyCut chooses the best method this Mac can draw with")
        for method in ladder where available.contains(method) { await draws(method) }
        await untaggedAndRefused()
        if capability.webgpu.available {
            await injected("lost", method: "webgpu", kind: .deviceLost, available: available)
            await injected("oom", method: "webgpu", kind: .outOfMemory, available: available)
            await failedAttemptKeepsItsMoments(available: available)
        } else if ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_EXPECT_NO_GPU"] == "1" {
            print("  ! methods: 9 checks not run (a page drawn with WebGPU, its injected failures, a moment that moves with the method): "
                + "this runner has no WebGPU (\(capability.webgpu.why ?? "no reason given")); SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 says so")
        } else {
            check(false, "WebGPU's injected failures need WebGPU (\(capability.webgpu.why ?? "")); set SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 only on a runner without it")
        }
        if capability.webgl2.available {
            await injected("webgl", method: "webgl2", kind: .contextLost, available: available)
            let own = await render(SecureChecks.job(GPUPages.losesItsContext, name: "method-own-loss", method: "webgl2"))
            check(own.rejected?.failure?.check == .noPageErrors && own.rejected?.failure?.message.contains("lost its own WebGL context") == true,
                  "a page that loses its own WebGL context makes a page error, not a step-down: \(own.rejected?.failure?.message ?? own.summary)")
        }
        await withoutWebGPU(webgl2: capability.webgl2.available)
    }

    /// Frame 12 of 24 (t = 0.5) in each method's own colour, and the result names the method.
    private static func draws(_ method: MotionMethod) async {
        var job = SecureChecks.job(GPUPages.ladder(), name: "method-\(method.rawValue)", method: method.rawValue)
        job.format = .prores4444
        let run = await render(job)
        guard let movie = run.render else { return check(false, "a \(method.rawValue) attempt renders: \(run.summary)") }
        let pixel = await MovieFrames.decode(movie.file, frames: [12])[12]?.pixel(x: 64, y: 64)
        let expected: (r: Int, g: Int, b: Int) = switch method {
        case .webgpu: (128, 0, 255)
        case .webgl2: (0, 255, 128)
        case .canvas2d: (255, 128, 0)
        }
        let right = pixel.map { abs($0.r - expected.r) <= 2 && abs($0.g - expected.g) <= 2 && abs($0.b - expected.b) <= 2 } ?? false
        check(movie.result.method == method.rawValue && right,
              "MOTION_RENDER.method is \(method.rawValue) and the page drew with it: \(pixel.map { "\($0)" } ?? "no frame")")
    }

    private static func untaggedAndRefused() async {
        let untagged = await render(SecureChecks.job(GPUPages.untagged, name: "method-untagged", method: nil))
        check(untagged.render != nil && untagged.render?.result.method == nil,
              "a page without the tag gets no method and draws as before: \(untagged.summary)")
        let told = await render(SecureChecks.job(GPUPages.untagged, name: "method-told", method: "webgl2"))
        check(told.summary.contains("doesn't name it"), "a method for a page without the tag is refused: \(told.summary)")
        let missing = await render(SecureChecks.job(GPUPages.tagged(Pages.plain, methods: "webgl2 2d"), name: "method-missing", method: "webgpu"))
        check(missing.summary.contains("doesn't name it"), "a method the page's tag doesn't name is refused: \(missing.summary)")
    }

    /// An injected failure is a capability failure with its kind and why; the next method then renders in a new run.
    private static func injected(_ what: String, method: String, kind: WebMotionCapabilityFailure.Kind, available: Set<MotionMethod>) async {
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_GPU", what)
        let failed = await runHelper(SecureChecks.job(GPUPages.ladder(), name: "inject-\(what)", method: method))
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_GPU", nil)
        guard case .capability(let failure)? = failed.error else {
            return check(false, "an injected \(what) is a capability failure, not a page error: \(failed.outcome)")
        }
        check(failure.kind == kind && failure.method == method && !failure.why.isEmpty,
              "an injected \(what) is recorded as \(kind.rawValue) of \(method): \(failure.why)")
        check(failed.processesEnded, "…the helper and its WebKit processes are gone before the next attempt (\(failed.processSummary))")
        guard let next = MotionMethods.choose(ladder, available: available, failed: [MotionMethod(rawValue: method)!]) else {
            return check(false, "a method is left after \(method) failed")
        }
        let again = await render(SecureChecks.job(GPUPages.ladder(), name: "after-\(what)", method: next.rawValue))
        check(again.render?.result.method == next.rawValue, "…and the next method, \(next.rawValue), renders in a new run: \(again.summary)")
    }

    /// Codex CXSHOTS3 B7: a capability failure carries the moments its attempt loaded, so the next attempt's can be compared (a page
    /// whose moment moves with the method is caught at the step-down). 1 s at 24 fps: 'land' at frame 12 with WebGPU, 18 without.
    private static func failedAttemptKeepsItsMoments(available: Set<MotionMethod>) async {
        let page = GPUPages.ladder(moments: "() => ({ land: MOTION_RENDER.method === 'webgpu' ? 0.5 : 0.75 })")
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_GPU", "lost")
        let failed = await render(SecureChecks.job(page, name: "moving-moment-lost", method: "webgpu"))
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_GPU", nil)
        guard case .failed(.capability(let failure)) = failed else {
            return check(false, "a device lost under a page with moments is a capability failure: \(failed.summary)")
        }
        check(failure.moments?.contains { $0.name == "land" && $0.frame == 12 } == true,
              "a capability failure carries the moments its attempt loaded: \(failure.moments.map { "\($0)" } ?? "none")")
        guard let next = MotionMethods.choose(ladder, available: available, failed: [.webgpu]) else {
            return check(false, "a method is left after webgpu failed")
        }
        let again = await render(SecureChecks.job(page, name: "moving-moment-next", method: next.rawValue))
        func shared(_ moments: [WebMotionMoment]?) -> [MotionMoment] { (moments ?? []).map { MotionMoment(name: $0.name, frame: $0.frame, time: $0.time) } }
        let differs = MotionMoments.disagreement(shared(failure.moments), shared(again.render?.result.moments))
        check(again.render != nil && differs != nil, "…so the next method, whose page moves the moment, is caught: \(differs ?? again.summary)")
    }

    /// macOS 15's WebView may have no WebGPU: simulated by switching WebKit's WebGPU off; the calibration says so and the
    /// choice falls to WebGL2, which renders.
    private static func withoutWebGPU(webgl2: Bool) async {
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_NO_WEBGPU", "1")
        defer { Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_NO_WEBGPU", nil) }
        guard let capability = try? await WebMotionRenderer.calibrate() else {
            return check(false, "the calibration runs with WebGPU switched off")
        }
        check(!capability.webgpu.available && capability.webgpu.why?.contains("not available") == true && capability.secureOrigin.proven,
              "with WebGPU switched off the calibration says it isn't there (\(capability.webgpu.why ?? "available")), the origin still proven")
        let available: Set<MotionMethod> = capability.webgl2.available ? [.webgl2] : []
        let chosen = MotionMethods.choose(ladder, available: available)
        let expected: MotionMethod = webgl2 ? .webgl2 : .canvas2d
        check(chosen == expected, "…so SkyCut chooses \(expected.rawValue)")
        let run = await render(SecureChecks.job(GPUPages.ladder(), name: "no-webgpu", method: chosen?.rawValue ?? "2d"))
        check(run.render?.result.method == expected.rawValue, "…which renders: \(run.summary)")
        var unproven = SecureChecks.job(GPUPages.ladder(), name: "no-webgpu-forced", method: "webgpu")
        unproven.capability = capability
        let forced = await runHelper(unproven)
        if case .capability(let failure)? = forced.error {
            check(failure.kind == .unavailable, "a webgpu attempt there is a capability failure (unavailable): \(failure.why)")
        } else {
            check(false, "a webgpu attempt without WebGPU is a capability failure: \(forced.outcome)")
        }
    }
}
