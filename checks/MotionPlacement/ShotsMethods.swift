import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit
@testable import SrtFlow

// The ladder through the real App and helper (docs/plans/2026-12-18-code-shots.md, sections 8.3 and 7.7), with WebGPU simulated away
// (macOS 15's case, plan section 2 item 7): a page that names its methods draws with the best this Mac has and records what it wanted
// and why not; an injected lost WebGL context steps down to 2D in a new run, under a key of its own, recording why; recovery redraws
// with the recorded method and never upgrades. On a Mac without WebGL2 the step-down from it can't be injected: said, not skipped.

@MainActor func runMotionShotMethodChecks(_ fixture: MotionFixture) async throws {
    try await checkRecordedCause()
    guard let real = try? await WebMotionRenderer.calibrate() else {
        return motionRequire(false, "the calibration run reports what this Mac can draw with")
    }
    var withoutGPU = real
    withoutGPU.webgpu = .init(available: false, why: "WebGPU is not available in this WebView (simulated).", adapter: nil)
    WebMotionCapabilities.forChecks = withoutGPU
    defer { WebMotionCapabilities.forChecks = nil }
    let first = try await WebMotionActions.place(record: ShotPage.record(fixture, ["tone": "#f0a020"], page: ladder), at: 4,
                                                 project: fixture.project)
    let best: MotionMethod = real.webgl2.available ? .webgl2 : .canvas2d
    let method = first.clip.webMotion?.provenance?.method
    motionRequire(method?.used == best.rawValue && method?.wanted == "webgpu" && method?.why?.contains("simulated") == true
                    && method?.kind == "unavailable",
                  "a page that names its methods draws with the best this Mac has, recording what it wanted and why not: \(String(describing: method))")
    let plain = try WebMotionCache.fingerprint(first.rendered.record, versions: WebMotionEnvironment.versions,
                                               fonts: WebMotionEnvironment.fontIdentities(WebMotionCache.fonts(of: first.rendered.record)))
    motionRequire(first.clip.webMotion?.provenance?.fingerprint != plain, "the method (and its adapter) is in the movie's key")
    guard real.webgl2.available else {
        // Only a runner that says it has no GPU may skip these (as the web-motion checks): anywhere else a missing WebGL2 is red.
        guard ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_EXPECT_NO_GPU"] == "1" else {
            return motionRequire(false, "the step-down from WebGL2 needs WebGL2 here (\(real.webgl2.why ?? "no reason")); set SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 only on a runner without it")
        }
        return print("  ! shots: 3 checks not run: no WebGL2 here, and SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 says so")
    }
    setenv("SRTFLOW_WEB_MOTION_TEST_GPU", "webgl", 1)
    let stepped = try await WebMotionActions.place(record: ShotPage.record(fixture, ["tone": "#20a0f0"], page: ladder), at: 6,
                                                   project: fixture.project)
    unsetenv("SRTFLOW_WEB_MOTION_TEST_GPU")
    let down = stepped.clip.webMotion?.provenance?.method
    motionRequire(down?.used == "2d" && down?.wanted == "webgpu" && down?.why?.contains("WebGL context was lost") == true
                    && down?.kind == "context_lost",
                  "a lost WebGL context steps down to 2D in a new run, recording why and its kind: \(String(describing: down))")
    // Recovery redraws with the recorded method: never an upgrade, also where the better one works again.
    let movie = stepped.clip.sourceURL
    fixture.resetUndo()
    try FileManager.default.removeItem(at: movie)
    fixture.project.revalidateMediaLocations()
    let deadline = Date().addingTimeInterval(45)
    while Date() < deadline, !(FileManager.default.fileExists(atPath: movie.path) && recoveryFinished(fixture.project)) {
        try await Task.sleep(for: .milliseconds(100))
    }
    let back = fixture.project.state.clip(with: stepped.clip.id)
    motionRequire(FileManager.default.fileExists(atPath: movie.path) && back?.sourceURL == movie && back?.webMotion?.provenance?.method?.used == "2d",
                  "recovery draws the stepped-down movie again with its recorded method, under its own name")
    // Codex CXSHOTS4 C5: part of the 2D shot drawn with a record that carries the WebGL2 shot's facts (as a template from it does):
    // the range is drawn with the method the kept frames were drawn with.
    guard let back, var other = first.clip.webMotion else { return }
    other.parametersJSON = ##"{"from":0.5,"late":"#2050f0","tone":"#20a0f0"}"##
    let part = try await WebMotionActions.place(record: other, replacing: back.id, range: 0.5...1.0, project: fixture.project)
    motionRequire(part.clip.webMotion?.parts != nil && part.clip.webMotion?.provenance?.method?.used == "2d",
                  "a range keeps the method its shot's kept frames were drawn with, whatever record it came with: \(String(describing: part.clip.webMotion?.provenance?.method))")
}

/// Why a render isn't the page's best when its best is there: a recorded cause is only said again for the very step it was recorded for,
/// the same method wanted and the same one used (Codex CXSHOTS5 B8: a range whose page names other methods showed the old page's cause).
@MainActor private func checkRecordedCause() async throws {
    func simulate(webgpu: Bool, webgl2: Bool) {
        WebMotionCapabilities.forChecks = WebMotionCapability(
            secureOrigin: .init(proven: webgpu, why: nil, details: []), webgpu: .init(available: webgpu, why: "No WebGPU (simulated).", adapter: nil),
            webgl2: .init(available: webgl2, why: "No WebGL2 (simulated).", adapter: nil), macOSBuild: "", webKit: "", machine: "")
    }
    defer { WebMotionCapabilities.forChecks = nil }
    simulate(webgpu: false, webgl2: true)
    /// The method a redraw (a range, or with `policy` a recovery) of a shot drawn as `recorded` gets, and why, when its page names `methods`.
    func next(_ methods: String, after recorded: WebMotionClipMethod,
              policy: WebMotionAttempts.Policy = .recordedOnly) async throws -> WebMotionClipMethod? {
        var record = WebMotionClipRecord(page: #"<!doctype html><html><head><meta name="skycut-methods" content="\#(methods)"></head><body></body></html>"#, fps: 30)
        record.provenance = WebMotionClipProvenance(fingerprint: "f", renderer: 4, macOS: "26.0", webKit: "621", method: recorded)
        return try await WebMotionAttempts(record, policy: policy).next()?.recorded
    }
    let noGPU = WebMotionClipMethod(used: "2d", wanted: "webgpu", why: "No WebGPU then.", kind: "unavailable")
    let other = try await next("webgl2 2d", after: noGPU)
    motionRequire(other?.used == "2d" && other?.wanted == "webgl2" && other?.kind == nil && other?.why == "The shot keeps the method its movie was drawn with.",
                  "a page that wants WebGL2 (there) and keeps the shot's 2D isn't said to lack WebGPU: \(String(describing: other))")
    let lost = WebMotionClipMethod(used: "2d", wanted: "webgl2", why: "The WebGL context was lost.", kind: "context_lost")
    let same = try await next("webgl2 2d", after: lost)
    motionRequire(same?.used == "2d" && same?.why == lost.why && same?.kind == lost.kind,
                  "the very step recorded keeps its cause: \(String(describing: same))")
    // Recovered where WebGPU is there and the movie's WebGL2 isn't: never an upgrade, and not for the cause of the step before.
    simulate(webgpu: true, webgl2: false)
    let further = try await next("webgpu webgl2 2d", after: .init(used: "webgl2", wanted: "webgpu", why: "No WebGPU then.", kind: "unavailable"),
                                 policy: .recorded)
    motionRequire(further?.used == "2d" && further?.wanted == "webgpu" && further?.why == "No WebGL2 (simulated)." && further?.kind == nil,
                  "a further step down says which method is missing now: \(String(describing: further))")
}

/// Names its methods; draws with WebGL2 when told so (a context the checks can lose), else on a 2D canvas.
private let ladder = #"""
<!doctype html><html><head><meta name="skycut-methods" content="webgpu webgl2 2d"></head>
<body style="margin:0;background:#000"><canvas id="g" style="position:absolute;left:0;top:0"></canvas><canvas id="c" style="position:absolute;left:0;top:0"></canvas><script>
const W=MOTION_RENDER.pixelWidth,H=MOTION_RENDER.pixelHeight;
const g=document.getElementById('g'),c=document.getElementById('c');g.width=W;g.height=H;c.width=W;c.height=H;
const gl=MOTION_RENDER.method==='webgl2'?g.getContext('webgl2',{preserveDrawingBuffer:true}):null;
const x=c.getContext('2d');
window.motion={frame(t){
  if(gl){gl.clearColor(0.2,0.4+t*0.4,0.6,1);gl.clear(gl.COLOR_BUFFER_BIT);}
  else{const P=MOTION_PARAMS;x.fillStyle=(P.from!==undefined&&t>=P.from)?P.late:P.tone;x.fillRect(0,0,W,H);x.fillStyle='#ffffff';x.fillRect(10+t*80,40,40,40);}
}};
</script></body></html>
"""#
