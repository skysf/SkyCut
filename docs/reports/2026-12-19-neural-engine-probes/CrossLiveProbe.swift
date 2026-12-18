// Neural Engine plan N1, the live-episode half, third run (see the report for why).
//
// Runs 1 and 2 found SkyCut's Vision networks compiled already and Kokoro's `.all` load not using the Neural Engine on this
// Mac, so neither had a default call that waited. This run makes one wait the only light way left: a Vision request kind
// SkyCut doesn't use, whose network this Mac may never have compiled (tried in turn until one waits). Beside that waiting
// request, in the same process: each Vision kind SkyCut uses (its own revisions) with no device, on the GPU and on the CPU;
// Kokoro's 5 s line with `.all` and with `.cpuAndGPU` (the pack on this Mac, read only); macOS's sound classifier as
// SoundLabelScores runs it (30 s of a synthetic tone and noise, its first run in this fresh binary). Then it waits for the
// waiting request, up to a cap. Output: one JSON object a line, no paths.

import AVFoundation
import CoreGraphics
import CoreML
import CoreText
import Foundation
import SoundAnalysis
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

func makeFrame() -> CGImage {
    let context = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.62, green: 0.78, blue: 0.93, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
    context.setFillColor(CGColor(red: 0.85, green: 0.35, blue: 0.2, alpha: 1))
    context.fillEllipse(in: CGRect(x: 840, y: 180, width: 320, height: 320))
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 72, nil)
    let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
    context.textPosition = CGPoint(x: 80, y: 560)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "NEURAL ENGINE PROBE", attributes: attributes)), context)
    return context.makeImage()!
}

// MARK: - Vision

/// Kinds SkyCut doesn't use: candidates for the waiting request.
let waiters: [(String, () -> VNRequest)] = [
    ("animals", { VNRecognizeAnimalsRequest() }),
    ("body_pose", { VNDetectHumanBodyPoseRequest() }),
    ("hand_pose", { VNDetectHumanHandPoseRequest() }),
    ("person_segmentation", { let request = VNGeneratePersonSegmentationRequest(); request.qualityLevel = .accurate; return request }),
    ("objectness_saliency", { VNGenerateObjectnessBasedSaliencyImageRequest() }),
    ("face_landmarks", { VNDetectFaceLandmarksRequest() }),
    ("face_quality", { VNDetectFaceCaptureQualityRequest() }),
    ("feature_print", { VNGenerateImageFeaturePrintRequest() }),
]

/// SkyCut's kinds, set as AIVision.perform sets them.
let skyCutKinds: [(String, () -> VNRequest)] = [
    ("faces", { VNDetectFaceRectanglesRequest() }),
    ("people", { VNDetectHumanRectanglesRequest() }),
    ("saliency", { VNGenerateAttentionBasedSaliencyImageRequest() }),
    ("labels", { VNClassifyImageRequest() }),
    ("text_accurate", {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.automaticallyDetectsLanguage = true
        text.usesLanguageCorrection = true
        return text
    }),
    ("text_fast", {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false
        return text
    }),
]

func isGPU(_ device: MLComputeDevice) -> Bool { if case .gpu = device { return true } else { return false } }
func isCPU(_ device: MLComputeDevice) -> Bool { if case .cpu = device { return true } else { return false } }

func perform(_ make: () -> VNRequest, _ placement: String, _ image: CGImage) -> [String: Any] {
    let request = make()
    var out: [String: Any] = ["placement": placement]
    if placement != "automatic", let stages = try? request.supportedComputeStageDevices {
        for (stage, devices) in stages {
            request.setComputeDevice(placement == "gpu" ? (devices.first(where: isGPU) ?? devices.first(where: isCPU))
                                                        : devices.first(where: isCPU), for: stage)
        }
    }
    let start = now()
    do {
        try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([request])
        out["ok"] = true
    } catch {
        out["ok"] = false
        out["error"] = "\(error)"
    }
    out["seconds"] = rounded(now() - start)
    return out
}

// MARK: - The sound classifier (SoundLabelScores' request: 3 s windows, no overlap)

final class LabelCollector: NSObject, SNResultsObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func request(_ request: SNRequest, didProduce result: SNResult) { lock.withLock { count += 1 } }
    var windows: Int { lock.withLock { count } }
}

func classify() -> [String: Any] {
    let rate = 16_000.0
    let samples = (0..<Int(rate * 30)).map { index -> Float in
        0.2 * sinf(2 * .pi * 440 * Float(index) / Float(rate)) + Float.random(in: -0.05...0.05)
    }
    let start = now()
    do {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: 3, preferredTimescale: CMTimeScale(rate))
        request.overlapFactor = 0
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let collector = LabelCollector()
        try analyzer.add(request, withObserver: collector)
        let setup = now() - start
        var position = 0
        while position < samples.count {
            let count = min(16_384, samples.count - position)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + position, count: count) }
            analyzer.analyze(buffer, atAudioFramePosition: AVAudioFramePosition(position))
            position += count
        }
        analyzer.completeAnalysis()
        return ["ok": true, "setup_seconds": rounded(setup), "seconds": rounded(now() - start), "windows": collector.windows]
    } catch {
        return ["ok": false, "error": "\(error)", "seconds": rounded(now() - start)]
    }
}

// MARK: - Kokoro

let line = "SkyCut reads this short line aloud to check how quickly its voice answers today."

func kokoro(_ directory: URL, _ units: MLComputeUnits, _ name: String) -> [String: Any] {
    var out: [String: Any] = ["units": name]
    let start = now()
    do {
        let engine = try KokoroEngine.load(from: directory, computeUnits: units)
        out["load_seconds"] = rounded(now() - start)
        let tokens = engine.phonemizer.tokenize(line, language: "en")
        var times: [Double] = []
        for _ in 0..<4 {
            let begin = now()
            _ = try engine.synthesize(tokens: tokens, voice: "af_heart", speed: 1)
            times.append(rounded(now() - begin))
        }
        out["line_seconds"] = times
        out["ok"] = true
    } catch {
        out["ok"] = false
        out["error"] = "\(error)"
    }
    out["seconds"] = rounded(now() - start)
    return out
}

@main
enum CrossLiveProbe {
    static func main() {
        _ = origin
        let pack = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) : nil
        let environment = ProcessInfo.processInfo.environment
        let waitFirst = Double(environment["PROBE_DEFAULT_WAIT"] ?? "") ?? 12
        let besideCap = Double(environment["PROBE_PLACED_CAP"] ?? "") ?? 30
        let finalCap = Double(environment["PROBE_FINAL_CAP"] ?? "") ?? 420
        let frame = makeFrame()
        emit(["event": "start", "probe": "cross", "os": ProcessInfo.processInfo.operatingSystemVersionString])

        var waiting: (String, Run)?
        for (name, make) in waiters {
            let run = detached { perform(make, "automatic", frame) }
            let returned = wait(run, upTo: waitFirst)
            var event: [String: Any] = ["event": "waiter", "kind": name, "returned": returned, "waited": rounded(now() - run.started)]
            if returned { event.merge(run.result) { mine, _ in mine } }
            emit(event)
            if !returned { waiting = (name, run); break }
        }
        guard let (waiterName, waiter) = waiting else {
            emit(["event": "no_waiter", "note": "every candidate returned at once: nothing to test beside"])
            emit(["event": "end"])
            exit(0)
        }

        for (name, make) in skyCutKinds {
            for placement in ["automatic", "gpu", "cpu"] {
                let run = detached { perform(make, placement, frame) }
                let back = wait(run, upTo: besideCap)
                var event: [String: Any] = ["event": "vision_beside", "kind": name, "placement": placement, "returned": back,
                                            "waiter_still_waiting": waiter.end == nil]
                if back { event.merge(run.result) { mine, _ in mine } }
                emit(event)
                if !back { break }
            }
        }
        if let pack {
            for (units, name) in [(MLComputeUnits.all, "all"), (.cpuAndGPU, "cpu_and_gpu")] {
                let run = detached { kokoro(pack, units, name) }
                let back = wait(run, upTo: 120)
                var event: [String: Any] = ["event": "kokoro_beside", "returned": back, "waiter_still_waiting": waiter.end == nil]
                if back { event.merge(run.result) { mine, _ in mine } }
                emit(event)
            }
        }
        let classifier = detached { classify() }
        let back = wait(classifier, upTo: 200)
        var event: [String: Any] = ["event": "classifier_beside", "returned": back, "waiter_still_waiting": waiter.end == nil]
        if back { event.merge(classifier.result) { mine, _ in mine } }
        emit(event)

        emit(["event": "beside_done"])
        let limit = now() + finalCap
        while now() < limit, waiter.end == nil { usleep(200_000) }
        var final: [String: Any] = ["event": "waiter_final", "kind": waiterName, "returned": waiter.end != nil,
                                    "after": rounded((waiter.end ?? now()) - waiter.started)]
        if waiter.end != nil { final.merge(waiter.result) { mine, _ in mine } }
        emit(final)
        emit(["event": "end"])
        exit(0)
    }
}
