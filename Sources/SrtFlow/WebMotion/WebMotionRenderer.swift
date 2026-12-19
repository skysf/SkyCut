import Foundation
import SrtFlowWebMotionKit

// MARK: - Rendering a motion web page into a movie
//
// `WebMotionRenderer.render(job)` → a movie at `job.output` (HEVC when every frame is opaque, else ProRes 4444 with
// premultiplied alpha: `WebMotionFormatRequest`), the page checks (MCP-75: loads, frame entry, same t twice, no empty
// frame, no page error, no timeout) and the renderer / system versions to store with the clip. A page that fails a check comes back as `.rejected` with the page's own error text
// (the AI fixes the page with it). The page runs in the helper process `skycut-web-motion`, never in SkyCut; SkyCut
// watches its memory and time and kills it when needed. One render at a time (three helpers at once measured slower
// than one helper drawing three pages).
// AI callers run inside `AIJobs` (App Nap, ai-control-mcp.md rule 59). Project persistence and placement are owned by
// WebMotionCache / WebMotionActions, and the tool by AIMotionTool. docs/architecture/web-motion-renderer.md.

struct WebMotionJob: Sendable {
    var page: String
    /// A JSON object (becomes `window.MOTION_PARAMS`).
    var parameters: Data
    var duration: Double
    var width: Int
    var height: Int
    var fps: Int
    /// Where the movie goes. Written next to it first, renamed over whatever is there in one step only when the page and the
    /// caller's `verify` passed.
    var output: URL
    var layoutHeight = WebMotionCaps.referenceLayoutHeight
    var seed = WebMotionCaps.defaultSeed
    var clockEpochMilliseconds = WebMotionCaps.defaultClockEpochMilliseconds
    var workers = WebMotionCaps.defaultWorkers
    var samples = WebMotionCaps.defaultSamples
    var alpha: WebMotionAlphaPath = .auto
    var format: WebMotionFormatRequest = .auto
    /// nil = `WebMotionLimits.standard(frames:)`.
    var limits: WebMotionLimits?
    /// How this attempt draws, for a page whose skycut-methods tag names it (`MotionMethods.choose`); nil for every other page.
    var method: String?
    /// A render the AI asked for in this call: a malformed `window.motion.moments` fails instead of being read as none.
    var strictMoments = false
    /// Only some frames drawn now, the others kept from a movie (a range render), or a composite drawn again from its recipe.
    var composite: WebMotionComposite?
    /// The calibration that admits a `webgpu` attempt (the helper refuses one without a proven, matching calibration).
    var capability: WebMotionCapability?

    func request(writingTo path: URL, task: WebMotionTask = .render) -> WebMotionRequest {
        WebMotionRequest(html: page, parametersJSON: String(decoding: parameters, as: UTF8.self), duration: duration,
                         width: width, height: height, fps: fps, outputPath: path.path, layoutHeight: layoutHeight,
                         seed: seed, clockEpochMilliseconds: clockEpochMilliseconds, workers: workers, samples: samples,
                         alpha: alpha, format: format, limits: limits, method: method, task: task, strictMoments: strictMoments,
                         composite: composite, capability: capability)
    }
}

struct WebMotionRender: Sendable {
    let file: URL
    /// Checks, frame hashes, alpha path, versions, timing.
    let result: WebMotionResult
    /// The most memory the render used at once (helper + its WebKit processes).
    let peakFootprint: UInt64
}

enum WebMotionRenderError: Error, CustomStringConvertible {
    case invalid([String])
    case helperMissing
    /// The page failed a check or a time limit: `result.failure.message` is the page's own error text.
    case rejected(WebMotionResult)
    /// SkyCut stopped the render (memory, or a helper that stopped keeping its own limits).
    case killed(WebMotionKill)
    /// The renderer could not do its job (a lock unavailable on this macOS, the encoder failed, it crashed).
    case rendererFailed(String)
    /// The method this attempt was given can't draw on this Mac (a lost or missing graphics device, no WebGL2): not the page's
    /// fault; the next method is tried in a new run.
    case capability(WebMotionCapabilityFailure)
    /// Part of the shot can't be drawn this way (the seams differ, a see-through frame into a movie without alpha, the kept
    /// movie changed…): render the whole shot.
    case partRefused(WebMotionPartRefusal)
    /// No method the page names can draw here (each one failed or isn't available): the last failure's kind, for the person's words,
    /// and the text for the AI.
    case noMethod(WebMotionCapabilityFailure.Kind, String)
    case cancelled

    var description: String {
        switch self {
        case .invalid(let problems): problems.joined(separator: " ")
        case .helperMissing: "The motion renderer (skycut-web-motion) is missing from SkyCut."
        case .rejected(let result): result.failure?.message ?? "The page did not pass SkyCut's checks."
        case .killed(let kill): kill.message
        case .rendererFailed(let message): message
        case .capability(let failure): failure.why
        case .partRefused(let refusal): refusal.message
        case .noMethod(_, let message): message
        case .cancelled: "The render was cancelled."
        }
    }
}

enum WebMotionRenderer {
    /// `verify` runs on `WebMotionCacheFiles.queue` once the helper passed every check and before anything at `job.output`
    /// is replaced: throwing there, like a failed install, leaves what was at `job.output` as it was. The movie then takes
    /// its place in one rename (`WebMotionCacheFiles.install`); what was there is never removed first. `publish`, when given,
    /// takes the place of that rename (the cache publishes a movie with its receipt, `WebMotionReceipts.publish`) and returns
    /// the result that stands for the movie now at `job.output`.
    static func render(_ job: WebMotionJob, watch: WebMotionHelperProcess.Watch = .init(),
                       verify: @escaping @Sendable (WebMotionResult) throws -> Void = { _ in },
                       publish: (@Sendable (_ staged: URL, _ result: WebMotionResult) throws -> WebMotionResult)? = nil)
        async throws -> WebMotionRender {
        guard let helper = helperURL() else { throw WebMotionRenderError.helperMissing }
        // A folder of this render's own beside the output: whatever the helper leaves, killed or not, goes with it, and nothing else does.
        let folder = job.output.deletingLastPathComponent()
            .appendingPathComponent(".skycut-web-motion-\(UUID().uuidString)", isDirectory: true)
        let work = folder.appendingPathComponent("movie.mov")
        let request = job.request(writingTo: work)
        let problems = request.problems()
        guard problems.isEmpty else { throw WebMotionRenderError.invalid(problems) }
        // Cancelled while another render is at work: it doesn't wait for its turn any longer.
        guard await WebMotionRenderGate.shared.enter() else { throw WebMotionRenderError.cancelled }
        defer { Task { await WebMotionRenderGate.shared.leave() } }
        if Task.isCancelled { throw WebMotionRenderError.cancelled }
        Quarantine.repairOwnBundleIfNeeded()
        try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }
        }.get()
        let report = await WebMotionHelperProcess().run(request, helper: helper, watch: watch)
        let output = job.output
        let installed = await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
            Result<WebMotionResult, Error> {
                defer { try? FileManager.default.removeItem(at: folder) }
                let result = try accepted(report.outcome)
                try verify(result)
                if let publish { return try publish(work, result) }
                do {
                    try WebMotionCacheFiles.install(work, at: output)
                } catch {
                    throw WebMotionRenderError.rendererFailed("The movie could not be moved into place: \(error.localizedDescription)")
                }
                return result
            }
        }
        return WebMotionRender(file: output, result: try installed.get(), peakFootprint: report.peakFootprint)
    }

    /// The result of a run that passed, or the error that says why not.
    static func accepted(_ outcome: WebMotionHelperProcess.Outcome) throws -> WebMotionResult {
        switch outcome {
        case .cancelled:
            throw WebMotionRenderError.cancelled
        case .killed(let kill, _):
            throw WebMotionRenderError.killed(kill)
        case .finished(let result?, let status, _, _) where status == WebMotionExitCode.accepted && result.accepted:
            return result
        case .finished(let result?, let status, _, _)
            where status == WebMotionExitCode.rejected || status == WebMotionExitCode.timeLimit:
            throw WebMotionRenderError.rejected(result)
        case .finished(let result?, let status, _, _) where status == WebMotionExitCode.capability && result.capabilityFailure != nil:
            // With the moments the attempt loaded, so the next attempt's can be compared with them (Codex CXSHOTS3 B7).
            var failure = result.capabilityFailure!
            failure.moments = failure.moments ?? result.moments
            throw WebMotionRenderError.capability(failure)
        case .finished(let result?, let status, _, _) where status == WebMotionExitCode.partRefused && result.partRefusal != nil:
            throw WebMotionRenderError.partRefused(result.partRefusal!)
        case .finished(let result, let status, let signaled, let log):
            if let message = result?.failure?.message { throw WebMotionRenderError.rendererFailed(message) }
            var message = signaled ? "The motion renderer was stopped by the system (signal \(status))."
                : "The motion renderer ended without a result (exit \(status))."
            if signaled, let fix = Quarantine.fixCommandIfFlagged { message += " SkyCut is quarantined; run: \(fix)" }
            let tail = log.split(separator: "\n").suffix(5).joined(separator: "\n")
            throw WebMotionRenderError.rendererFailed(tail.isEmpty ? message : message + "\n" + tail)
        }
    }

    /// Measures what this Mac's WebView can draw with (`WebMotionCapability`): the helper's calibration run, under the same
    /// lock, gate and watch as a render; nothing is written. docs/plans/2026-12-18-code-shots.md, section 8.4.
    static func calibrate(watch: WebMotionHelperProcess.Watch = .init()) async throws -> WebMotionCapability {
        guard let helper = helperURL() else { throw WebMotionRenderError.helperMissing }
        let job = WebMotionJob(page: "<!doctype html>", parameters: Data("{}".utf8), duration: 1, width: 64, height: 16, fps: 1,
                               output: FileManager.default.temporaryDirectory.appendingPathComponent("calibration.mov"))
        let request = job.request(writingTo: job.output, task: .calibrate)
        guard await WebMotionRenderGate.shared.enter() else { throw WebMotionRenderError.cancelled }
        defer { Task { await WebMotionRenderGate.shared.leave() } }
        if Task.isCancelled { throw WebMotionRenderError.cancelled }
        Quarantine.repairOwnBundleIfNeeded()
        let report = await WebMotionHelperProcess().run(request, helper: helper, watch: watch)
        guard let capability = try accepted(report.outcome).capability else {
            throw WebMotionRenderError.rendererFailed("The motion renderer's calibration reported nothing.")
        }
        return capability
    }

    /// `SRTFLOW_WEB_MOTION_HELPER` (checks), the app bundle's Contents/Helpers, or next to SkyCut's own executable
    /// (`swift run`, where SwiftPM builds every product into one folder).
    static func helperURL() -> URL? {
        let manager = FileManager.default
        if let override = ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_HELPER"], !override.isEmpty {
            return manager.isExecutableFile(atPath: override) ? URL(fileURLWithPath: override) : nil
        }
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/skycut-web-motion"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("skycut-web-motion"),
        ].compactMap { $0 }
        return candidates.first { manager.isExecutableFile(atPath: $0.path) }
    }
}

/// One render at a time, in the order asked.
actor WebMotionRenderGate {
    static let shared = WebMotionRenderGate()
    private var busy = false
    private var waiting: [(id: UUID, turn: CheckedContinuation<Bool, Never>)] = []

    /// false: cancelled before its turn came; there is nothing to leave then.
    func enter() async -> Bool {
        guard busy else {
            busy = true
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { turn in
                if Task.isCancelled { turn.resume(returning: false) } else { waiting.append((id, turn)) }
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
    }

    private func giveUp(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).turn.resume(returning: false)
    }

    func leave() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().turn.resume(returning: true) }
    }
}
