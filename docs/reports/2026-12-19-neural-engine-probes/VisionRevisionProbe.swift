// Neural Engine plan N1, the live-episode half for Vision, second run (see the report for why).
//
// The first run (VisionLiveProbe) found SkyCut's Vision networks already compiled in macOS's shared model cache, so no default
// request waited and nothing could be tested "beside a waiting default request". This run makes a default request wait the
// only light way there is: an older revision of each request kind SkyCut uses, whose network this Mac may never have
// compiled. For each kind it starts every older revision with no device chosen; for each one still waiting after
// PROBE_DEFAULT_WAIT seconds, it runs (while that request waits) the same revision on the GPU and on the CPU, and SkyCut's own
// revision with no device, on the GPU and on the CPU. Then it waits for the waiting requests, up to a cap.
// Output: one JSON object a line, no paths.

import CoreGraphics
import CoreML
import CoreText
import Foundation
import Vision

let origin = Double(DispatchTime.now().uptimeNanoseconds)
func now() -> Double { (Double(DispatchTime.now().uptimeNanoseconds) - origin) / 1e9 }
func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

func emit(_ fields: [String: Any]) {
    var fields = fields
    fields["t"] = rounded(now())
    let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
    var text = String(decoding: data, as: UTF8.self)
    for pattern in [#"(/private)?/(tmp|var/folders)/[^"\s]+"#, #"/Users/[^/"\s]+"#] {
        text = text.replacingOccurrences(of: pattern, with: "<local>", options: .regularExpression)
    }
    print(text)
    fflush(stdout)
}

final class Run: @unchecked Sendable {
    private let lock = NSLock()
    private var finished: Double?
    private var output: [String: Any] = [:]
    let started = now()
    func finish(_ result: [String: Any]) { lock.lock(); finished = now(); output = result; lock.unlock() }
    var end: Double? { lock.lock(); defer { lock.unlock() }; return finished }
    var result: [String: Any] { lock.lock(); defer { lock.unlock() }; return output }
}

func detached(_ body: @escaping @Sendable () -> [String: Any]) -> Run {
    let run = Run()
    let thread = Thread { run.finish(body()) }
    thread.stackSize = 8 << 20
    thread.start()
    return run
}

func wait(_ run: Run, upTo seconds: Double) -> Bool {
    let limit = now() + seconds
    while now() < limit, run.end == nil { usleep(20_000) }
    return run.end != nil
}

enum Kind: String, CaseIterable {
    case faces, people, saliency, labels
    case textAccurate = "text_accurate", textFast = "text_fast"

    /// As AIVision.perform sets them; `revision` nil keeps the request's default (SkyCut's).
    func request(revision: Int? = nil) -> VNRequest {
        let request: VNRequest
        switch self {
        case .faces: request = VNDetectFaceRectanglesRequest()
        case .people: request = VNDetectHumanRectanglesRequest()
        case .saliency: request = VNGenerateAttentionBasedSaliencyImageRequest()
        case .labels: request = VNClassifyImageRequest()
        case .textAccurate:
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.automaticallyDetectsLanguage = true
            text.usesLanguageCorrection = true
            request = text
        case .textFast:
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .fast
            text.usesLanguageCorrection = false
            request = text
        }
        if let revision { request.revision = revision }
        return request
    }

    var revisions: [Int] {
        switch self {
        case .faces: return Array(VNDetectFaceRectanglesRequest.supportedRevisions)
        case .people: return Array(VNDetectHumanRectanglesRequest.supportedRevisions)
        case .saliency: return Array(VNGenerateAttentionBasedSaliencyImageRequest.supportedRevisions)
        case .labels: return Array(VNClassifyImageRequest.supportedRevisions)
        case .textAccurate, .textFast: return Array(VNRecognizeTextRequest.supportedRevisions)
        }
    }
}

enum Placement: String { case automatic, gpu, cpu }

func deviceName(_ device: MLComputeDevice) -> String {
    switch device {
    case .cpu: return "cpu"
    case .gpu: return "gpu"
    case .neuralEngine: return "neural_engine"
    @unknown default: return "other"
    }
}

func isGPU(_ device: MLComputeDevice) -> Bool { if case .gpu = device { return true } else { return false } }
func isCPU(_ device: MLComputeDevice) -> Bool { if case .cpu = device { return true } else { return false } }

func perform(_ kind: Kind, revision: Int?, _ placement: Placement, _ image: CGImage) -> [String: Any] {
    let request = kind.request(revision: revision)
    var out: [String: Any] = ["revision": request.revision]
    if placement != .automatic {
        do {
            var chosen: [String: String] = [:]
            for (stage, devices) in try request.supportedComputeStageDevices {
                let pick = placement == .gpu ? (devices.first(where: isGPU) ?? devices.first(where: isCPU))
                    : devices.first(where: isCPU)
                request.setComputeDevice(pick, for: stage)
                chosen[stage.rawValue] = request.computeDevice(for: stage).map(deviceName) ?? "automatic"
            }
            out["stages_set"] = chosen
        } catch {
            out["place_error"] = "\(error)"
        }
    }
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    let start = now()
    do {
        try handler.perform([request])
        out["ok"] = true
    } catch {
        out["ok"] = false
        out["error"] = "\(error)"
    }
    out["seconds"] = rounded(now() - start)
    out["results"] = request.results?.count ?? -1
    return out
}

func makeFrame() -> CGImage {
    let width = 1280, height = 720
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.62, green: 0.78, blue: 0.93, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 0.85, green: 0.35, blue: 0.2, alpha: 1))
    context.fillEllipse(in: CGRect(x: 840, y: 180, width: 320, height: 320))
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 72, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.05, alpha: 1),
    ]
    for (index, line) in ["NEURAL ENGINE PROBE", "Frame 12 of 24"].enumerated() {
        context.textPosition = CGPoint(x: 80, y: 560 - CGFloat(index) * 120)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes)), context)
    }
    return context.makeImage()!
}

let environment = ProcessInfo.processInfo.environment
let waitFirst = Double(environment["PROBE_DEFAULT_WAIT"] ?? "") ?? 12
let placedCap = Double(environment["PROBE_PLACED_CAP"] ?? "") ?? 60
let finalCap = Double(environment["PROBE_FINAL_CAP"] ?? "") ?? 420
let frame = makeFrame()
emit(["event": "start", "probe": "vision-revisions", "os": ProcessInfo.processInfo.operatingSystemVersionString])

var waiting: [(Kind, Int, Run)] = []
for kind in Kind.allCases {
    let current = kind.request().revision
    emit(["event": "revisions", "kind": kind.rawValue, "skycut": current, "supported": kind.revisions])
    for revision in kind.revisions where revision != current {
        let automatic = detached { perform(kind, revision: revision, .automatic, frame) }
        let returned = wait(automatic, upTo: waitFirst)
        var line: [String: Any] = ["event": "older_default", "kind": kind.rawValue, "returned": returned,
                                   "waited": rounded(now() - automatic.started)]
        if returned { line.merge(automatic.result) { mine, _ in mine } }
        emit(line)
        guard !returned else { continue }
        waiting.append((kind, revision, automatic))
        // Beside it: the same revision placed, then SkyCut's revision with no device and placed.
        let trials: [(Int?, Placement)] = [(revision, .gpu), (revision, .cpu), (nil, .automatic), (nil, .gpu), (nil, .cpu)]
        for (trialRevision, placement) in trials {
            let run = detached { perform(kind, revision: trialRevision, placement, frame) }
            let back = wait(run, upTo: placedCap)
            var line: [String: Any] = ["event": "beside", "kind": kind.rawValue, "waiting_revision": revision,
                                       "placement": placement.rawValue, "skycut_revision": trialRevision == nil,
                                       "returned": back, "default_still_waiting": automatic.end == nil]
            if back { line.merge(run.result) { mine, _ in mine } }
            emit(line)
        }
    }
}
emit(["event": "placed_done"])
let limit = now() + finalCap
while now() < limit, waiting.contains(where: { $0.2.end == nil }) { usleep(200_000) }
for (kind, revision, run) in waiting {
    var line: [String: Any] = ["event": "older_default_final", "kind": kind.rawValue, "revision": revision,
                               "returned": run.end != nil, "after": rounded((run.end ?? now()) - run.started)]
    if run.end != nil { line.merge(run.result) { mine, _ in mine } }
    emit(line)
}
emit(["event": "end"])
exit(0)
