import CryptoKit
import Darwin
import Foundation
import SrtFlowWebMotionKit
import WebKit

// MARK: - The calibration run: what this Mac's WebView can draw with, measured under the production lock
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 8.1 and 8.4): two fixed pages of the helper's own, never the caller's.
// - The legacy load (`about:blank`, the lock a `webgl2` or `2d` attempt gets): its surface, and a WebGL2 context cleared to
//   green and snapshotted (with the adapter's identity).
// - The secure load (`https://motion.skycut.invalid/`, the lock a `webgpu` attempt gets): the navigation delegate allowed
//   exactly that URL once and refuses a second navigation; the page is a secure context at that origin; storage and cookies
//   are refused; its surface minus the legacy page's is nothing but the GPU (and crypto.randomUUID, which the clock seeds),
//   so a capability a newer WebKit adds fails the proof instead of slipping through; then a device is made, an offscreen
//   canvas cleared to blue is copied into a 2D canvas and snapshotted.
// Anything unproven: WebGPU is unavailable, with why. The lock is never relaxed to make the proof pass.
// Does not own: the locks (`Lockdown`), the GPU rules (`PageClockGPU`), caching or choosing (SkyCut).

@MainActor
final class CapabilityRun {
    private let ruleList: WKContentRuleList
    private let retain: (PageWorker) -> Void
    private let report = HelperReport.shared
    private let limit: Double

    init(ruleList: WKContentRuleList, retain: @escaping (PageWorker) -> Void) {
        self.ruleList = ruleList
        self.retain = retain
        limit = WebMotionLimits.standard(frames: 1).load
    }

    /// Names the secure page may have that the legacy page hasn't: the GPU, and randomUUID (seeded by the clock).
    static func allowedAddition(_ name: String) -> Bool {
        name == "navigator.gpu" || name == "Navigator.prototype.gpu" || name == "crypto.randomUUID" || name == "Crypto.prototype.randomUUID"
            || name.hasPrefix("window.GPU") || name.hasPrefix("GPU") || name.hasPrefix("window.WGSLLanguageFeatures")
            || name.hasPrefix("WGSLLanguageFeatures.prototype.")
    }

    func run() async throws -> WebMotionCapability {
        let legacy = try await open(secure: false)
        let legacySurface = try await surface(of: legacy)
        let webgl2 = try await measureWebGL2(legacy)
        report.progress("calibrate", done: 1, total: 2)
        var proof: WebMotionCapability.Proof
        var webgpu: WebMotionCapability.Method
        do {
            let page = try await open(secure: true)
            proof = try await prove(page, legacySurface: legacySurface)
            webgpu = .init(available: false, why: proof.why, adapter: nil)
            if proof.proven { webgpu = try await measureWebGPU(page) }
            if proof.proven { proof = try await refusesSecondNavigation(page, proof) }
            if !proof.proven { webgpu = .init(available: false, why: proof.why, adapter: nil) }
        } catch {
            // The secure lock can't even be set up here (a WebKit without one of its switches, say): WebGPU is unavailable, with
            // why, and what was measured of the legacy load stands. The lock is never relaxed to get further.
            let why = "SkyCut's secure page origin is not proven on this Mac: \(error)"
            (proof, webgpu) = (.init(proven: false, why: why, details: []), .init(available: false, why: why, adapter: nil))
        }
        report.progress("calibrate", done: 2, total: 2)
        let versions = HelperRun.versions()
        return WebMotionCapability(secureOrigin: proof, webgpu: webgpu, webgl2: webgl2, macOSBuild: versions.macOSBuild,
                                   webKit: versions.webKit, machine: Self.machine())
    }

    // MARK: Pages

    private static let html = """
        <!doctype html><html><head><style>html,body{margin:0;background:transparent;overflow:hidden}\
        canvas{position:absolute;top:0;width:16px;height:16px}</style></head><body>\
        <canvas id="gl" width="16" height="16" style="left:0"></canvas><canvas id="gpu" width="16" height="16" style="left:16px"></canvas>\
        <script>window.motion = { frame() {} };</script></body></html>
        """

    /// A calibration page with the lock (and the GPU rules) a `webgpu` attempt, or a `webgl2` one, gets.
    private func open(secure: Bool) async throws -> PageWorker {
        let method = secure ? "webgpu" : "webgl2"
        let request = WebMotionRequest(html: Self.html, parametersJSON: "{}", duration: 1, width: 64, height: 16, fps: 1,
                                       outputPath: "/dev/null.mov", layoutHeight: 16, method: method)
        let configuration = try Lockdown.configuration(ruleList: ruleList, scripts: [
            PageClock.bootstrap(seed: request.seed, epochMilliseconds: request.clockEpochMilliseconds, method: method, inject: nil),
            PageClock.parameters(for: request),
        ], secure: secure)
        let page = try PageWorker(configuration: configuration, points: CGSize(width: 64, height: 16), zoom: 1, pixels: (64, 16),
                                  transparent: true, secure: secure)
        retain(page)
        let loaded = try await Deadline.within(limit, "A calibration page did not load within \(Deadline.format(limit)) s.") {
            try await page.load(WebMotionPageHTML.locked(Self.html))
            return try await page.finishLoading()
        }
        report.addProcesses(page.processIdentifiers)
        guard loaded.ratio == 1 else { throw HelperFailure(description: "WebKit drew the calibration page at \(loaded.ratio)x.") }
        return page
    }

    private func evaluate(_ page: PageWorker, _ body: String) async throws -> Any? {
        try await Deadline.within(limit, "A calibration step took longer than \(Deadline.format(limit)) s.") { try await page.evaluate(body) }
    }

    /// The page's surface; a measurement that is missing, of the wrong type, empty or without the names every page has is no
    /// measurement (Codex CXSHOTS3 B4: it used to read as an empty surface, which added nothing and passed).
    private func surface(of page: PageWorker, secure: Bool = false) async throws -> Set<String> {
        let script = secure && Self.testMeasure == "surface" ? "return null;" : CapabilityScripts.surface
        guard let names = try await evaluate(page, script) as? [String], names.count >= 100,
              names.contains("window.document"), names.contains("navigator.userAgent") else {
            throw HelperFailure(description: "the page's surface could not be measured")
        }
        return Set(names)
    }

    /// Checks only (`SRTFLOW_WEB_MOTION_TEST_MEASURE=surface|storage`): the secure page's surface, or its storage verdict, comes
    /// back missing, as from a WebKit that answers differently: the proof must fail, never pass on nothing.
    static var testMeasure: String? { ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_MEASURE"] }

    // MARK: The secure origin's proof (section 8.1)

    private func prove(_ page: PageWorker, legacySurface: Set<String>) async throws -> WebMotionCapability.Proof {
        let url = Lockdown.secureOrigin.absoluteString
        var details = page.navigation.decided
        var problems: [String] = []
        if page.navigation.decided != ["allowed " + url] { problems.append("the navigation delegate saw \(page.navigation.decided)") }
        let state = try await evaluate(page, """
            let cookie = '';
            try { document.cookie = 'skycut=1'; cookie = document.cookie; } catch (error) {}
            let storage = 'absent';
            try { if (typeof localStorage !== 'undefined' && localStorage) { localStorage.setItem('skycut', '1'); storage = 'kept'; } }
            catch (error) { storage = 'refused'; }
            return { secure: window.isSecureContext === true, href: String(location.href), origin: String(self.origin), cookie\(Self.testMeasure == "storage" ? "" : ", storage") };
            """) as? [String: Any] ?? [:]
        let secureContext = (state["secure"] as? Bool).map { String($0) } ?? "?"
        details.append("secure context: \(secureContext), origin: \(state["origin"] as? String ?? "?"), "
            + "cookie: '\(state["cookie"] as? String ?? "?")', storage: \(state["storage"] as? String ?? "?")")
        if state["secure"] as? Bool != true || state["href"] as? String != url || state["origin"] as? String != "https://" + (Lockdown.secureOrigin.host ?? "") {
            problems.append("the page is not a secure context at \(url)")
        }
        if (state["cookie"] as? String ?? "?") != "" { problems.append("cookies are kept") }
        // Only a refusal (or no storage at all) proves it: "kept", or an answer that is missing, is not a proof.
        if !["refused", "absent"].contains(state["storage"] as? String ?? "") {
            problems.append(state["storage"] as? String == "kept" ? "local storage is kept" : "local storage could not be measured")
        }
        let added = try await surface(of: page, secure: true).subtracting(legacySurface).filter { !Self.allowedAddition($0) }.sorted()
        if !added.isEmpty {
            problems.append("the secure context adds \(added.count) capabilities SkyCut doesn't switch off: "
                + added.prefix(12).joined(separator: ", "))
        }
        details.append("added besides the GPU: \(added.isEmpty ? "nothing" : added.prefix(12).joined(separator: ", "))")
        guard problems.isEmpty else {
            return .init(proven: false, why: "SkyCut's secure page origin is not proven on this Mac: " + problems.joined(separator: "; ") + ".",
                         details: details)
        }
        return .init(proven: true, why: nil, details: details)
    }

    /// Only the first load: a page navigating to the same origin again is refused and stays where it is.
    private func refusesSecondNavigation(_ page: PageWorker, _ proof: WebMotionCapability.Proof) async throws -> WebMotionCapability.Proof {
        let again = Lockdown.secureOrigin.absoluteString + "again"
        _ = try await evaluate(page, "location.href = '\(again)'; return null;")
        try await Task.sleep(nanoseconds: 300_000_000)
        let href = try await evaluate(page, "return String(location.href);") as? String
        var details = proof.details
        details.append("a second navigation: \(page.navigation.decided.last ?? "none"), the page stays at \(href ?? "?")")
        guard page.navigation.decided.contains("cancelled " + again), href == Lockdown.secureOrigin.absoluteString else {
            return .init(proven: false, why: "SkyCut's secure page origin is not proven on this Mac: a second navigation was not refused.",
                         details: details)
        }
        return .init(proven: true, why: nil, details: details)
    }

    // MARK: Methods (section 8.4)

    private func measureWebGPU(_ page: PageWorker) async throws -> WebMotionCapability.Method {
        let value = try await evaluate(page, CapabilityScripts.webgpu) as? [String: Any] ?? [:]
        guard value["ok"] as? Bool == true else {
            return .init(available: false, why: value["why"] as? String ?? "WebGPU could not draw here.", adapter: nil)
        }
        guard try await snapshotPixel(page, x: 24) == [255, 0, 0, 255] else {
            return .init(available: false, why: "A WebGPU frame copied into a 2D canvas did not reach the snapshot.", adapter: nil)
        }
        return .init(available: true, why: nil, adapter: Self.identity(value))
    }

    private func measureWebGL2(_ page: PageWorker) async throws -> WebMotionCapability.Method {
        let value = try await evaluate(page, CapabilityScripts.webgl2) as? [String: Any] ?? [:]
        guard value["ok"] as? Bool == true else {
            return .init(available: false, why: value["why"] as? String ?? "WebGL2 could not draw here.", adapter: nil)
        }
        guard try await snapshotPixel(page, x: 8) == [0, 255, 0, 255] else {
            return .init(available: false, why: "A WebGL2 frame did not reach the snapshot.", adapter: nil)
        }
        return .init(available: true, why: nil, adapter: Self.identity(value))
    }

    /// The BGRA bytes of pixel (x, 8) of a snapshot of the page.
    private func snapshotPixel(_ page: PageWorker, x: Int) async throws -> [UInt8] {
        let image = try await Deadline.within(limit, "A calibration snapshot took longer than \(Deadline.format(limit)) s.") {
            try await page.snapshot()
        }
        let frame = FrameMemory(width: 64, height: 16), scratch = FrameMemory(width: 64, height: 16)
        let bytes = try FrameCapture.write(.single(image), into: frame.base, bytesPerRow: frame.bytesPerRow, scratch: scratch)
        let pixel = bytes.pixel(x: x, y: 8)
        return [pixel.b, pixel.g, pixel.r, pixel.a]
    }

    /// "vendor/architecture/device/description" and a digest of everything else the page reported (features, limits, extensions).
    static func identity(_ value: [String: Any]) -> String {
        let names = (value["identity"] as? [String: Any] ?? [:]).keys.sorted().map { "\((value["identity"] as? [String: Any])?[$0] ?? "")" }
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return names.joined(separator: "/") + " " + digest.prefix(16)
    }

    static func machine() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }
}
