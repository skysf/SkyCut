import Foundation
import SrtFlowWebMotionKit

// The secure origin, only where it is proven (docs/plans/2026-12-18-code-shots.md, section 8.1): the calibration run proves
// it under the production lock (one delegate URL, the first load only, a secure context, nothing added but the GPU,
// storage and cookies refused); a WebKit that adds a capability SkyCut doesn't switch off fails the proof and WebGPU is
// unavailable, while the legacy load renders as before; the reach and hostile pages are refused at that origin too.

enum SecureChecks {
    /// The proven calibration every webgpu job is sent with (`job`): the helper admits the secure origin only with one that proved
    /// it on this system (Codex CXSHOTS3 B4). Set by the first normal calibration of a group.
    nonisolated(unsafe) static var admitted: WebMotionCapability?

    /// The helper's gate also wants WebGPU there. On a Mac whose origin is proven but that has no graphics adapter (GitHub's runners)
    /// the calibration is sent saying it has one: the reach and hostile pages never ask for an adapter, so the network lock is checked at
    /// the origin itself on CI too, through the production gate as it is (it still refuses an unproven calibration or another system's).
    /// SkyCut never sends such a render: it chooses WebGPU only where the calibration says it draws (`MotionMethods.choose`).
    static func admit(_ capability: WebMotionCapability) {
        guard capability.secureOrigin.proven else { return }
        var sent = capability
        if !sent.webgpu.available { sent.webgpu = .init(available: true, why: nil, adapter: "none: the checks' word") }
        admitted = sent
    }

    /// The `count` checks of a group that draw with WebGPU. They run where there is an adapter, and are counted there, so the number said
    /// elsewhere is the true one. They are left out, saying so, only on a runner that says it has no graphics adapter
    /// (`SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1`: GitHub's macOS runners, 2026-12-19), and only for that: the origin proven, WebGPU there, no
    /// adapter found. Any other reason is red there too, and a WebGL2 that doesn't draw is red everywhere: GitHub's runners have it (Codex
    /// CXSHOTS9). The one place that reads the variable: checks/web-motion-wiring.sh.
    static func needsAdapter(_ group: String, _ count: Int, _ what: String, _ capability: WebMotionCapability, _ checks: () async -> Void) async {
        let why = capability.webgpu.why ?? "no reason given"
        if capability.webgpu.available {
            let before = Tally.shared.count
            await checks()
            let run = Tally.shared.count - before
            return check(run == count, "\(group): the checks that draw with WebGPU are the \(count) a runner without an adapter leaves out (\(run) ran)")
        }
        guard ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_EXPECT_NO_GPU"] == "1", capability.secureOrigin.proven,
              why == "WebGPU found no graphics adapter." else {
            return check(false, "\(group) needs WebGPU (\(what)), and only a runner that says it has no graphics adapter may leave it out: \(why)")
        }
        print("  ! \(group): \(count) checks not run (\(what)): this runner has no graphics adapter for WebGPU, as it says")
    }

    static func run() async {
        section("The secure origin, proven under the lock")
        await proof()
        await missingSwitch()
        await brokenProof()
        await gate()
        await unmeasured()
        await reachAtTheOrigin()
        await hostileAtTheOrigin()
    }

    private static func proof() async {
        let capability: WebMotionCapability
        do { capability = try await WebMotionRenderer.calibrate() } catch {
            return check(false, "the calibration run ends with a capability report: \(error)")
        }
        let proof = capability.secureOrigin
        admit(capability)
        check(proof.proven, "the document loads at https://motion.skycut.invalid/ under the unchanged locks: \(proof.why ?? "proven")")
        check(proof.details.first == "allowed https://motion.skycut.invalid/",
              "the navigation delegate allowed exactly that URL, first: \(proof.details.first ?? "nothing")")
        check(proof.details.contains { $0.hasPrefix("a second navigation: cancelled https://motion.skycut.invalid/again") },
              "a second navigation to the same origin is cancelled and the page stays: \(proof.details.last ?? "")")
        check(proof.details.contains("added besides the GPU: nothing"), "the secure context adds nothing but the GPU: \(proof.details)")
        check(proof.details.contains { $0.contains("secure context: true") && $0.contains("cookie: ''") && !$0.contains("storage: kept") },
              "the page is a secure context, cookies and storage are refused")
        check(!capability.macOSBuild.isEmpty && !capability.webKit.isEmpty && !capability.machine.isEmpty,
              "the capability names the macOS build, WebKit and Mac it was measured on (\(capability.machine))")
        check(capability.webgl2.available && capability.webgl2.adapter?.isEmpty == false,
              "WebGL2 draws here and names its adapter: " + (capability.webgl2.why ?? capability.webgl2.adapter ?? ""))
    }

    /// A WebKit without one of the secure origin's switches: the secure load is refused, the calibration still reports.
    private static func missingSwitch() async {
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_MISSING_SWITCH", "1")
        defer { Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_MISSING_SWITCH", nil) }
        guard let capability = try? await WebMotionRenderer.calibrate() else {
            return check(false, "a calibration on a WebKit missing a secure switch still reports what it measured")
        }
        check(!capability.secureOrigin.proven && capability.secureOrigin.why?.contains("NoSuchFeatureForChecks") == true
                && !capability.webgpu.available,
              "a missing secure switch: WebGPU unavailable with why: \(capability.secureOrigin.why ?? "proven")")
        check(capability.webgl2.available, "…and WebGL2 measured as before: \(capability.webgl2.why ?? "it draws")")
    }

    private static func brokenProof() async {
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_BREAK_SECURE", "1")
        defer { Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_BREAK_SECURE", nil) }
        guard let capability = try? await WebMotionRenderer.calibrate() else {
            return check(false, "a calibration whose proof fails still reports")
        }
        check(!capability.secureOrigin.proven && capability.secureOrigin.why?.contains("AudioWorklet") == true,
              "a capability the lock doesn't switch off fails the proof, by name: \(capability.secureOrigin.why ?? "proven")")
        check(!capability.webgpu.available && capability.webgpu.why == capability.secureOrigin.why,
              "…and WebGPU is unavailable there, with why")
        check(capability.webgl2.available, "…while the legacy load (WebGL2, 2D) is unaffected")
        let legacy = await render(job(GPUPages.ladder(), name: "after-broken-proof", method: "2d"))
        check(legacy.render?.result.method == "2d", "a 2D attempt renders with the legacy load: \(legacy.summary)")
        await refused("the calibration whose proof failed", capability, why: capability.secureOrigin.why ?? "?")
    }

    /// The helper admits the secure origin only with a calibration that proved it on this very system (Codex CXSHOTS3 B4). Each thing the
    /// gate asks for is taken from the admitted calibration alone, the rest left as it was, so no other condition can refuse in its place
    /// (Codex CXSHOTS9: the one whose proof failed had no WebGPU either): without any one of the gate's conditions a line here is red.
    private static func gate() async {
        guard let admitted else { return check(false, "the calibration proved the origin here, so its gate can be tried") }
        let elsewhere = "it was measured on another system"
        await refused("no calibration", nil, why: "no calibration came with it")
        let taken: [(String, String, (inout WebMotionCapability) -> Void)] = [
            ("without the origin's proof", "the proof was taken", { $0.secureOrigin = .init(proven: false, why: "the proof was taken", details: $0.secureOrigin.details) }),
            ("without WebGPU", "WebGPU was taken", { $0.webgpu = .init(available: false, why: "WebGPU was taken", adapter: $0.webgpu.adapter) }),
            ("from another macOS build", elsewhere, { $0.macOSBuild = "0A000" }),
            ("from another WebKit", elsewhere, { $0.webKit = "0.0" }),
            ("from another Mac", elsewhere, { $0.machine = "Mac0,0" }),
        ]
        for (label, why, take) in taken {
            var sent = admitted
            take(&sent)
            await refused("a calibration \(label)", sent, why: why)
        }
    }

    /// Refused by the gate itself, in its own words: a page that loaded and then found no adapter would be another failure.
    private static func refused(_ label: String, _ sent: WebMotionCapability?, why: String) async {
        var attempt = job(GPUPages.ladder(), name: "webgpu-refused", method: "webgpu")
        attempt.capability = sent
        let outcome = await render(attempt)
        guard case .failed(.capability(let failure)) = outcome else {
            return check(false, "a webgpu render sent with \(label) is refused before any page loads: \(outcome.summary)")
        }
        check(failure.kind == .unavailable && failure.why == "SkyCut's secure page origin is not proven for this render: \(why).",
              "a webgpu render sent with \(label) is refused before any page loads, as unavailable: \(failure.why)")
    }

    /// A measurement that comes back missing never proves the origin (Codex CXSHOTS3 B4: an empty surface and a missing storage
    /// verdict both passed).
    private static func unmeasured() async {
        for (what, why) in [("surface", "surface could not be measured"), ("storage", "storage could not be measured")] {
            Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_MEASURE", what)
            let capability = try? await WebMotionRenderer.calibrate()
            Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_MEASURE", nil)
            check(capability.map { !$0.secureOrigin.proven && !$0.webgpu.available && $0.secureOrigin.why?.contains(why) == true } == true,
                  "a secure \(what) measurement that comes back missing fails the proof: "
                    + (capability.map { $0.secureOrigin.why ?? "proven" } ?? "no report"))
        }
    }

    private static func reachAtTheOrigin() async {
        guard let listener = try? NetworkListener() else { return check(false, "the local TCP + UDP listener started") }
        defer { listener.stop() }
        for (name, page, attempts) in ReachPages.reaching(port: listener.port) {
            listener.reset()
            Fixture.setEnvironment(ReachChecks.linger, "2.5")
            let run = await runHelper(job(GPUPages.tagged(page), name: "secure-\(name)", method: "webgpu", limits: Fixture.tight))
            Fixture.setEnvironment(ReachChecks.linger, nil)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let seen = listener.counts
            check(seen.connections.isEmpty && seen.datagrams == 0, "\(name) page at the secure origin: nothing left it "
                + "(\(seen.connections.count) connections, \(seen.datagrams) datagrams)")
            check(run.processesEnded && !run.timedOut, "…and the helper and its WebKit processes ended (\(run.processSummary))")
            check(run.attempts == attempts, "…its script ran through every attempt there: \(run.attemptSummary(of: attempts))")
            check(run.triedAndBlocked(port: listener.port),
                  "…and the one of its first frame comes back as a page error: " + (run.rejected?.pageErrors.first ?? run.outcome))
        }
        let token = "secret-\(UUID().uuidString)"
        let secret = Fixture.folder.appendingPathComponent("secure-secret.txt")
        try? token.write(to: secret, atomically: true, encoding: .utf8)
        let files = await runHelper(job(GPUPages.tagged(ReachPages.files(secret: secret.path)), name: "secure-files", method: "webgpu",
                                        limits: Fixture.tight))
        let fileSummary = ReachPages.summary(in: files.rejected?.pageErrors ?? [])
        check(fileSummary?.count == 4 && fileSummary?.values.allSatisfy { $0.hasPrefix("blocked:") } == true
                && !(files.rejected?.pageErrors ?? []).joined().contains(token),
              "a local file stays out of reach at the secure origin: \(fileSummary.map { "\($0)" } ?? files.outcome)")
        let access = await runHelper(job(GPUPages.tagged(ReachPages.access(token: "secure")), name: "secure-access", method: "webgpu",
                                         limits: Fixture.tight))
        let summary = ReachPages.summary(in: access.rejected?.pageErrors ?? [])
        let names = ["camera", "microphone", "location", "clipboard", "notifications", "storage"]
        // A write that went through reads "blocked:wrote; …" (the fixture throws after it to end the attempt): only a write the page
        // couldn't make is a refusal (Codex CXSHOTS3 B5).
        check(names.allSatisfy { summary?[$0]?.hasPrefix("blocked:") == true } && summary?["storage"]?.contains(ReachPages.wrote) == false,
              "camera, microphone, location, clipboard, notifications and storage are refused at the secure origin: "
              + (summary.map { "\($0)" } ?? access.outcome))
    }

    private static func hostileAtTheOrigin() async {
        let loop = await runHelper(job(GPUPages.tagged(Pages.loopInFrame), name: "secure-loop", method: "webgpu", limits: Fixture.tight))
        check(loop.rejected?.failure?.check == .noTimeout && loop.processesEnded,
              "an endless loop at the secure origin is stopped at its limit: \(loop.rejected?.failure?.message ?? loop.outcome)")
        let error = await runHelper(job(GPUPages.tagged(Pages.errorInFrame), name: "secure-error", method: "webgpu", limits: Fixture.tight))
        check(error.rejected?.failure?.message.contains("Can't find variable: undefinedFunction") == true,
              "a page error at the secure origin comes back verbatim: \(error.rejected?.failure?.message ?? error.outcome)")
        let state = await runHelper(job(GPUPages.tagged(Pages.keepsState), name: "secure-state", method: "webgpu", limits: Fixture.tight))
        check(state.rejected?.failure?.check == .sameTwice, "a page keeping state at the secure origin fails \"same t twice\"")
        let entry = await runHelper(job(GPUPages.tagged(Pages.noFrameEntry), name: "secure-entry", method: "webgpu", limits: Fixture.tight))
        check(entry.rejected?.failure?.check == .frameEntry, "a page without motion.frame at the secure origin fails \"frame entry\"")
    }

    /// A ladder job: 128 × 128 (the smallest layout height is 120 CSS px), 24 fps, 1 s, the given method.
    static func job(_ html: String, name: String, method: String?, limits: WebMotionLimits? = nil, fps: Int = 24,
                    samples: Int = 4) -> WebMotionJob {
        var job = Fixture.job(html, name: name, width: 128, height: 128, fps: fps, limits: limits, samples: samples)
        job.method = method
        if method == "webgpu" { job.capability = admitted }
        return job
    }
}
