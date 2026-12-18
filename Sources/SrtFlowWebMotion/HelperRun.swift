import Darwin
import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit
import WebKit

// MARK: - One render, start to finish
//
// Owns the order: versions → time limits → network lock → the method (a page that names its methods: the one SkyCut chose,
// checked against the page's own tag; `webgpu` alone loads at the secure origin) → calibration (device scale, then which
// alpha path) → page instances loaded and validated → `FramePasses` (frames, checks, movie) → the exit. A calibration run
// (`WebMotionTask.calibrate`) measures this Mac's WebView instead (`CapabilityRun`). Every way out goes through
// `HelperReport.finish`; a capability failure exits `capability` (the method can't draw here: SkyCut steps down).
// Does not own: drawing a frame (`FramePasses`, `PageWorker`), the locks (`Lockdown`), the GPU rules (`PageClockGPU`).
// docs/architecture/web-motion-renderer.md.

/// The renderer could not do its job (not the page's fault).
struct HelperFailure: Error, CustomStringConvertible {
    let description: String
}

@MainActor
final class HelperRun {
    let request: WebMotionRequest
    private let report = HelperReport.shared
    private var ruleList: WKContentRuleList?
    private var deviceScale = 1.0
    private var path: WebMotionAlphaPath = .fast
    private var workers: [PageWorker] = []
    /// A `webgpu` attempt: its pages load at the secure origin.
    private var secure: Bool { request.method == MotionMethod.webgpu.rawValue }
    /// Every page instance made, kept until the process exits: a page rejected while loading stays alive (and keeps its
    /// WebKit process) until the result is out, instead of being torn down mid-attempt by going out of scope.
    private var created: [PageWorker] = []
    private lazy var processTracker = PageProcessTracker(
        read: { [weak self] in self?.created.flatMap { $0.processIdentifiers } ?? [] },
        emit: { HelperReport.shared.addProcesses($0) })

    init(request: WebMotionRequest) {
        self.request = request
    }

    func run() async -> Never {
        processTracker.start()
        report.beforeFinish = { [processTracker] in processTracker.finish() }
        report.versions = HelperRun.versions()
        Deadline.startTotal(request.limits.total)
        Deadline.watchParent()
        do {
            try await prepareLock()
            if request.task == .calibrate {
                report.capability = try await CapabilityRun(ruleList: try lockedRules(), retain: retain).run()
                report.finish(WebMotionExitCode.accepted)
            }
            try checkMethod()
            try admitSecureOrigin()
            report.method = request.method
            try await calibrate()
            report.timing.setupSeconds = report.elapsed
            if let composite = request.composite {
                try await CompositeRun(request: request, composite: composite, drawer: FrameDrawer(request: request, path: path)) {
                    [unowned self] source, count in
                    let loaded = try await loadSource(source == 0 ? own : composite.earlier[source - 1], count: count)
                    return (loaded.workers, loaded.moments)
                }.run()
            } else {
                try await loadPages()
                try await FramePasses(request: request, workers: workers, path: path).run()
            }
            report.finish(WebMotionExitCode.accepted)
        } catch let refusal as WebMotionPartRefusal {
            report.partRefusal = refusal
            report.finish(WebMotionExitCode.partRefused)
        } catch let failure as PageFailure {
            report.fail(failure)
            report.finish(WebMotionExitCode.rejected)
        } catch let failure as CapabilityFailure {
            report.capabilityFailure = WebMotionCapabilityFailure(method: request.method ?? "", kind: failure.kind, why: failure.why,
                                                                  moments: report.moments)
            report.finish(WebMotionExitCode.capability)
        } catch {
            report.internalFailure("\(error)")
        }
    }

    private func prepareLock() async throws {
        let store = FileManager.default.temporaryDirectory
            .appendingPathComponent("skycut-web-motion-\(getpid())-rules", isDirectory: true)
        report.onExit { try? FileManager.default.removeItem(at: store) }
        let limit = request.limits.load
        ruleList = try await Deadline.within(limit, "Preparing the network lock took longer than \(Deadline.format(limit)) s.") {
            try await Lockdown.compileRuleList(storeDirectory: store)
        }
        // The compiled list lives in memory now; the store was only needed to compile it.
        try? FileManager.default.removeItem(at: store)
    }

    private func lockedRules() throws -> WKContentRuleList {
        guard let ruleList else { throw HelperFailure(description: "The network lock was not prepared.") }
        return ruleList
    }

    private func retain(_ page: PageWorker) {
        created.append(page)
        processTracker.sample()
    }

    /// The request's own page (source 0 of a composite).
    private var own: WebMotionSource { WebMotionSource(html: request.html, parametersJSON: request.parametersJSON) }

    /// The locked configuration for one page: its parameters, and the clock (with the GPU rules for a page with a method).
    private func configuration(for source: WebMotionSource? = nil) throws -> WKWebViewConfiguration {
        var page = request
        if let source { (page.html, page.parametersJSON) = (source.html, source.parametersJSON) }
        return try Lockdown.configuration(ruleList: try lockedRules(), scripts: [
            PageClock.bootstrap(seed: request.seed, epochMilliseconds: request.clockEpochMilliseconds, method: request.method,
                                inject: PageClockGPU.injected),
            PageClock.parameters(for: page),
        ], secure: secure)
    }

    /// A method is sent only for a page whose skycut-methods tag names it (SkyCut chose it with the same rule), every page of a
    /// composite included; a page without the tag gets none and renders exactly as before.
    private func checkMethod() throws {
        guard let method = request.method else { return }
        for page in [own] + (request.composite?.earlier ?? []) {
            guard case .methods(let named) = MotionMethods.declared(in: page.html),
                  let chosen = MotionMethod(rawValue: method), named.contains(chosen) else {
                throw HelperFailure(description: "The method \(method) was sent for a page whose skycut-methods tag doesn't name it.")
            }
        }
    }

    /// A `webgpu` attempt loads at the secure origin only with the calibration that proved it on this very system: the origin's
    /// proof and WebGPU, measured on this macOS build, WebKit and Mac. Anything else can't draw with WebGPU here: a capability
    /// failure (SkyCut steps down), before any page loads (Codex CXSHOTS3 B4: the method string alone used to admit it).
    private func admitSecureOrigin() throws {
        guard secure else { return }
        let versions = HelperRun.versions()
        guard let proof = request.capability, proof.secureOrigin.proven, proof.webgpu.available,
              proof.macOSBuild == versions.macOSBuild, proof.webKit == versions.webKit, proof.machine == CapabilityRun.machine() else {
            let why = request.capability.map { $0.secureOrigin.why ?? $0.webgpu.why ?? "it was measured on another system" } ?? "no calibration came with it"
            throw CapabilityFailure(kind: .unavailable, why: "SkyCut's secure page origin is not proven for this render: \(why).")
        }
    }

    /// Measures WebKit's backing scale on a calibration page at zoom 1 (the pinned scale wherever WebKit takes the pin,
    /// `BackingScale`), redraws it at 1× and checks the alpha: the fast path when it reads right (or was asked for), the
    /// public black-and-white path otherwise (`.auto`, user 2026-11-16).
    private func calibrate() async throws {
        let size = CGSize(width: WebMotionAlphaCalibration.cssWidth, height: WebMotionAlphaCalibration.cssHeight)
        let pixels = (Int(size.width), Int(size.height))
        let wantFast = request.alpha != .public
        let page = try PageWorker(configuration: try configuration(), points: size, zoom: 1, pixels: pixels, transparent: wantFast,
                                  secure: secure)
        retain(page)
        let limit = request.limits.load
        let loadDeadline = ProcessInfo.processInfo.systemUptime + limit
        let loaded = try await Deadline.within(limit, "The calibration page did not load within \(Deadline.format(limit)) s.") {
            try await page.load(WebMotionPageHTML.locked(LoadMemoryProbe.calibrationHTML(request)))
            try await LoadMemoryProbe.record(page, deadline: loadDeadline)
            return try await page.finishLoading()
        }
        report.addProcesses(page.processIdentifiers)
        guard loaded.ratio >= 1 else { throw HelperFailure(description: "WebKit reported a backing scale of \(loaded.ratio).") }
        deviceScale = loaded.ratio
        page.resize(points: CGSize(width: size.width / deviceScale, height: size.height / deviceScale), zoom: 1 / deviceScale)
        let frame = FrameMemory(width: pixels.0, height: pixels.1)
        let scratch = FrameMemory(width: pixels.0, height: pixels.1)
        var fastProblem: String?
        if wantFast {
            let bytes = try FrameCapture.write(try await capture(page, backdrop: false), into: frame.base,
                                               bytesPerRow: frame.bytesPerRow, scratch: scratch)
            fastProblem = WebMotionAlphaCalibration.problem(bytes)
            if fastProblem == nil {
                path = .fast
                report.alpha = WebMotionAlphaReport(path: .fast, fastPathProblem: nil,
                                                    calibration: WebMotionAlphaCalibration.summary(bytes), deviceScale: deviceScale)
                return
            }
            if request.alpha == .fast {
                throw HelperFailure(description: "The fast transparent background is wrong on this Mac: \(fastProblem ?? "")")
            }
        }
        let bytes = try FrameCapture.write(try await capture(page, backdrop: true), into: frame.base,
                                           bytesPerRow: frame.bytesPerRow, scratch: scratch)
        if let publicProblem = WebMotionAlphaCalibration.problem(bytes) {
            throw HelperFailure(description: "No way of making the background transparent works on this Mac. Fast: "
                + "\(fastProblem ?? "not tried"). Public: \(publicProblem)")
        }
        path = .public
        report.alpha = WebMotionAlphaReport(path: .public, fastPathProblem: fastProblem ?? "The public path was requested.",
                                            calibration: WebMotionAlphaCalibration.summary(bytes), deviceScale: deviceScale)
    }

    private func capture(_ page: PageWorker, backdrop: Bool) async throws -> CapturedFrame {
        let limit = request.limits.snapshot
        return try await Deadline.within(limit, "Capturing the calibration page took longer than \(Deadline.format(limit)) s.") {
            _ = try await page.draw(t: 0, backdrop: backdrop ? "#000" : nil)
            let first = try await page.snapshot()
            guard backdrop else { return .single(first) }
            try await page.setBackdrop("#fff")
            return .pair(black: first, white: try await page.snapshot())
        }
    }

    /// Loads the page in each instance (the workers draw frames in turn) and checks what the page reports.
    private func loadPages() async throws {
        let count = min(request.workers, request.frameCount)
        let start = report.elapsed
        let loaded = try await loadSource(own, count: count)
        workers = loaded.workers
        report.moments = loaded.moments
        report.timing.loadSeconds = report.elapsed - start
        report.pass(.loads, "Loaded on \(count) page instance\(count == 1 ? "" : "s") in "
            + String(format: "%.2f", report.timing.loadSeconds) + " s.")
        var entry = "window.motion.frame(t) is defined."
        if let declared = loaded.declared, abs(declared - request.duration) > 0.5 / Double(request.fps) {
            entry += " The page says its duration is \(declared) s; \(request.duration) s were rendered."
        }
        report.pass(.frameEntry, entry)
    }

    /// One page loaded in `count` instances, each checked; its moments, the same in every instance.
    private func loadSource(_ source: WebMotionSource, count: Int) async throws
        -> (workers: [PageWorker], moments: [WebMotionMoment], declared: Double?) {
        let points = CGSize(width: Double(request.width) / deviceScale, height: Double(request.height) / deviceScale)
        let zoom = request.pixelRatio / deviceScale
        let html = WebMotionPageHTML.locked(source.html)
        let limit = request.limits.load
        var declared: Double?
        var moments: MotionMoments.Reading?
        var loadedWorkers: [PageWorker] = []
        for index in 0..<count {
            let worker = try PageWorker(configuration: try configuration(for: source), points: points, zoom: zoom,
                                        pixels: (request.width, request.height), transparent: path == .fast, secure: secure)
            retain(worker)
            let loaded: PageWorker.Loaded
            do {
                loaded = try await Deadline.within(limit, "The page did not finish loading within \(Deadline.format(limit)) s "
                    + "(an endless loop or a very slow script while loading?).", check: .loads) {
                    try await worker.load(html)
                    return try await worker.finishLoading()
                }
            } catch let ended as LockedNavigation.ProcessEnded {
                throw PageFailure(check: .loads, message: ended.description, time: nil)
            }
            report.addProcesses(worker.processIdentifiers)
            try validate(loaded)
            moments = try agree(moments, reading(loaded))
            declared = loaded.declaredDuration
            loadedWorkers.append(worker)
            report.progress("load", done: index + 1, total: count)
        }
        return (loadedWorkers, try keep(moments ?? .none), declared)
    }

    // MARK: Moments (docs/plans/2026-12-18-code-shots.md, section 5)

    /// What one page instance declared, read with the shared rules on this render's grid.
    private func reading(_ loaded: PageWorker.Loaded) -> MotionMoments.Reading {
        if let error = loaded.momentsError { return .malformed(error) }
        return MotionMoments.read(json: loaded.momentsJSON, lastFrame: request.frameCount - 1,
                                  lastTime: request.time(ofFrame: request.frameCount - 1), frameOf: request.firstFrame(atOrAfter:))
    }

    /// Every page instance must declare the same, or the page is not a picture of its parameters: "same t twice" fails with both.
    private func agree(_ first: MotionMoments.Reading?, _ next: MotionMoments.Reading) throws -> MotionMoments.Reading {
        guard let first, first != next else { return next }
        var why = "The page's moments differ between page instances."
        if case .declared(let a) = first, case .declared(let b) = next, let differs = MotionMoments.disagreement(a, b) { why = differs }
        throw PageFailure(check: .sameTwice, message: why, time: nil)
    }

    /// The moments on the render's frames. A malformed declaration fails "frame entry" in a render asked for in this call, and is
    /// read as none, with a warning, anywhere else.
    private func keep(_ reading: MotionMoments.Reading) throws -> [WebMotionMoment] {
        switch reading {
        case .none:
            return []
        case .declared(let seconds):
            return MotionMoments.snap(seconds, frameOf: request.firstFrame(atOrAfter:), timeOf: request.time(ofFrame:))
                .map { WebMotionMoment(name: $0.name, frame: $0.frame, time: $0.time) }
        case .malformed(let why):
            guard !request.strictMoments else { throw PageFailure(check: .frameEntry, message: why, time: nil) }
            report.momentWarnings.append("The page's moments were read as none: " + why)
            return []
        }
    }

    private func validate(_ loaded: PageWorker.Loaded) throws {
        // Fail closed: a `webgpu` attempt's page must have the origin the lock gave it, in a secure context; every other page has
        // about:blank's opaque origin. The origin, not the address: a page may change its address within its origin (pushState).
        let origin = secure ? "https://" + (Lockdown.secureOrigin.host ?? "") : "null"
        guard loaded.secureContext == secure, loaded.origin == origin else {
            throw HelperFailure(description: "SkyCut's page lock did not hold: the page's origin is \(loaded.origin.prefix(80)) "
                + "(secure context: \(loaded.secureContext)).")
        }
        if let capability = loaded.capability { throw capability }
        if !loaded.errors.isEmpty {
            report.addPageErrors(loaded.errors)
            report.pass(.loads, "Loaded, with errors.")
            throw PageFailure(check: .noPageErrors, message: loaded.errors[0], time: nil)
        }
        guard loaded.hasFrame else {
            throw PageFailure(check: .frameEntry, message: "The page does not define window.motion.frame(t). SkyCut draws "
                + "every frame by calling it with the time in seconds.", time: nil)
        }
        let fits = abs(loaded.width - request.layoutWidth) <= 1 && abs(loaded.height - request.layoutHeight) <= 1
            && abs(loaded.ratio - request.pixelRatio) <= 0.01
        guard fits else {
            let scale = loaded.ratio * deviceScale / request.pixelRatio
            throw HelperFailure(description: "The renderer could not fix the page's size: the page sees "
                + "\(loaded.width)×\(loaded.height) CSS px at \(loaded.ratio)x, expected "
                + "\(request.layoutWidth)×\(request.layoutHeight) at \(request.pixelRatio)x (WebKit's backing scale "
                + "\(scale) for this page instance, \(deviceScale) for the calibration page).")
        }
    }

    static func versions() -> WebMotionVersions {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var build = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &build, &size, nil, 0)
        let webKit = Bundle(for: WKWebView.self).infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        return WebMotionVersions(renderer: WebMotionVersion.renderer,
                                 macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                                 macOSBuild: String(cString: build), webKit: webKit)
    }
}
