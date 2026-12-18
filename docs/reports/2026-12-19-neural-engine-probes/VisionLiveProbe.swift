// Neural Engine plan N1, the live-episode half for Vision (docs/plans/2026-12-18-neural-engine-status.md section 10).
//
// Built fresh and run by run-live.sh while macOS's compile service is busy. For each Vision request kind SkyCut uses
// (AIVision.perform: faces, people, saliency, labels, text accurate, text fast) it starts one request with no device chosen
// (the "default" request, as SkyCut sends it today), waits until that request has waited, then runs the same kind twice with
// every stage it lists on the GPU (the CPU where a stage lists no GPU) and twice with every stage on the CPU, and records
// whether each returned while the default request still waited. Then it waits for the default requests, up to a cap.
// Output: one JSON object a line, no paths (scrubbed), so the raw log can be committed as evidence.

import CoreGraphics
import CoreML
import CoreText
import Foundation
import Vision

let origin = DispatchTime.now().uptimeNanoseconds
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds - origin) / 1e9 }

func scrub(_ text: String) -> String {
    var out = text
    for pattern in [#"(/private)?/(tmp|var/folders)/[^"\s]+"#, #"/Users/[^/"\s]+"#] {
        out = out.replacingOccurrences(of: pattern, with: "<local>", options: .regularExpression)
    }
    return out
}

func emit(_ fields: [String: Any]) {
    var fields = fields
    fields["t"] = (now() * 1000).rounded() / 1000
    let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
    print(scrub(String(decoding: data, as: UTF8.self)))
    fflush(stdout)
}

/// One request on its own thread; `end` is set once, when it returns.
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

    /// The same requests, set the same way, as AIVision.perform.
    func request() -> VNRequest {
        switch self {
        case .faces: return VNDetectFaceRectanglesRequest()
        case .people: return VNDetectHumanRectanglesRequest()
        case .saliency: return VNGenerateAttentionBasedSaliencyImageRequest()
        case .labels: return VNClassifyImageRequest()
        case .textAccurate:
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.automaticallyDetectsLanguage = true
            text.usesLanguageCorrection = true
            return text
        case .textFast:
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .fast
            text.usesLanguageCorrection = false
            return text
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

/// Every stage the request lists, with the devices it lists for it.
func stages(_ request: VNRequest) -> [String: [String]] {
    guard let supported = try? request.supportedComputeStageDevices else { return ["error": ["unreadable"]] }
    var out: [String: [String]] = [:]
    for (stage, devices) in supported { out[stage.rawValue] = devices.map(deviceName) }
    return out
}

/// Puts every listed stage on the GPU (the CPU where a stage lists no GPU) or on the CPU; returns what each stage got.
func place(_ request: VNRequest, _ placement: Placement) throws -> [String: String] {
    guard placement != .automatic else { return [:] }
    var chosen: [String: String] = [:]
    for (stage, devices) in try request.supportedComputeStageDevices {
        let pick = placement == .gpu ? (devices.first(where: isGPU) ?? devices.first(where: isCPU)) : devices.first(where: isCPU)
        request.setComputeDevice(pick, for: stage)
        let set = request.computeDevice(for: stage)
        chosen[stage.rawValue] = set.map(deviceName) ?? "automatic"
    }
    return chosen
}

func perform(_ kind: Kind, _ placement: Placement, _ image: CGImage) -> [String: Any] {
    let request = kind.request()
    var out: [String: Any] = [:]
    do { out["stages_set"] = try place(request, placement) } catch { out["place_error"] = "\(error)" }
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    let start = now()
    do {
        try handler.perform([request])
        out["ok"] = true
    } catch {
        out["ok"] = false
        out["error"] = "\(error)"
    }
    out["seconds"] = ((now() - start) * 1000).rounded() / 1000
    out["results"] = request.results?.count ?? -1
    if let text = request as? VNRecognizeTextRequest {
        out["text"] = (text.results ?? []).prefix(3).compactMap { $0.topCandidates(1).first?.string }
    }
    if let labels = request as? VNClassifyImageRequest {
        out["top_label"] = (labels.results ?? []).max { $0.confidence < $1.confidence }?.identifier ?? ""
    }
    return out
}

/// A synthetic frame: a sky, a round subject and two lines of text, so every request has something to find.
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

// MARK: - The run

let waitFirst = Double(ProcessInfo.processInfo.environment["PROBE_DEFAULT_WAIT"] ?? "") ?? 20
let placedCap = Double(ProcessInfo.processInfo.environment["PROBE_PLACED_CAP"] ?? "") ?? 90
let finalCap = Double(ProcessInfo.processInfo.environment["PROBE_FINAL_CAP"] ?? "") ?? 420
let frame = makeFrame()
emit(["event": "start", "probe": "vision", "os": ProcessInfo.processInfo.operatingSystemVersionString,
      "devices": MLComputeDevice.allComputeDevices.map(deviceName)])

var defaults: [(Kind, Run)] = []
for kind in Kind.allCases {
    emit(["event": "stages", "kind": kind.rawValue, "supported": stages(kind.request())])
    let automatic = detached { perform(kind, .automatic, frame) }
    defaults.append((kind, automatic))
    let returned = wait(automatic, upTo: waitFirst)
    var line: [String: Any] = ["event": "default_first_wait", "kind": kind.rawValue, "returned": returned,
                               "waited": ((now() - automatic.started) * 1000).rounded() / 1000]
    if returned { line.merge(automatic.result) { mine, _ in mine } }
    emit(line)
    placements: for placement in [Placement.gpu, .cpu] {
        for attempt in 1...2 {
            let run = detached { perform(kind, placement, frame) }
            let back = wait(run, upTo: placedCap)
            var line: [String: Any] = ["event": "placed", "kind": kind.rawValue, "placement": placement.rawValue,
                                       "attempt": attempt, "returned": back, "default_still_waiting": automatic.end == nil]
            if back { line.merge(run.result) { mine, _ in mine } }
            emit(line)
            if !back { continue placements }
        }
    }
}

emit(["event": "placed_done"])
let limit = now() + finalCap
while now() < limit, defaults.contains(where: { $0.1.end == nil }) { usleep(200_000) }
for (kind, run) in defaults {
    var line: [String: Any] = ["event": "default_final", "kind": kind.rawValue, "returned": run.end != nil,
                               "after": (((run.end ?? now()) - run.started) * 1000).rounded() / 1000]
    if run.end != nil { line.merge(run.result) { mine, _ in mine } }
    emit(line)
}
emit(["event": "end"])
exit(0)
