// Neural Engine plan N1, the live-episode half for Kokoro (docs/plans/2026-12-18-neural-engine-status.md sections 5, 10).
//
// Built fresh with Sources/SrtFlowKokoro by run-live.sh and run while macOS's compile service is busy. It loads the Kokoro
// pack already on this Mac (read only) with `.all`, as SkyCut does today (the "default" call), and after that call has waited,
// loads a second engine with `.cpuAndGPU` and reads the same 5 s line: does it return while the default call waits? If the
// default call returns within the cap, both engines read the line in ABBA order (A = `.all`, B = `.cpuAndGPU`) for the
// comparison the plan asks for (code shots plan 12.2's spread). Output: one JSON object a line, no paths.

import CoreML
import Foundation

// In a library-mode file a global is set on first use, which can come after `DispatchTime.now()` in `now()`: subtract as
// Double, never as UInt64 (the first run of this probe trapped on that underflow).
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

/// The engines the runs share; each is touched by one thread at a time (the runs are sequential once loaded).
final class Engines: @unchecked Sendable {
    var all: KokoroEngine?
    var gpu: KokoroEngine?
}

let line = "SkyCut reads this short line aloud to check how quickly its voice answers today."
let voice = "af_heart"

func read(_ engine: KokoroEngine) throws -> [String: Any] {
    let tokens = engine.phonemizer.tokenize(line, language: "en")
    let start = now()
    let output = try engine.synthesize(tokens: tokens, voice: voice, speed: 1)
    return ["seconds": rounded(now() - start), "audio_seconds": rounded(Double(output.samples.count) / 24_000),
            "tokens": tokens.count, "truncated": output.truncated]
}

func loadAndRead(_ directory: URL, _ units: MLComputeUnits, _ name: String, into engines: Engines) -> [String: Any] {
    var out: [String: Any] = ["units": name]
    let start = now()
    do {
        let engine = try KokoroEngine.load(from: directory, computeUnits: units)
        out["load_seconds"] = rounded(now() - start)
        if units == .all { engines.all = engine } else { engines.gpu = engine }
        out["first"] = try read(engine)
        var steady: [Double] = []
        for _ in 0..<3 { steady.append(try read(engine)["seconds"] as? Double ?? -1) }
        out["steady_seconds"] = steady
        out["ok"] = true
    } catch {
        out["ok"] = false
        out["error"] = "\(error)"
        out["seconds"] = rounded(now() - start)
    }
    return out
}

@main
enum KokoroLiveProbe {
    static func main() {
        _ = origin
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else { print("usage: KokoroLiveProbe <pack folder>"); exit(64) }
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let environment = ProcessInfo.processInfo.environment
        let waitFirst = Double(environment["PROBE_DEFAULT_WAIT"] ?? "") ?? 30
        let placedCap = Double(environment["PROBE_PLACED_CAP"] ?? "") ?? 240
        let finalCap = Double(environment["PROBE_FINAL_CAP"] ?? "") ?? 420
        let engines = Engines()
        emit(["event": "start", "probe": "kokoro", "os": ProcessInfo.processInfo.operatingSystemVersionString, "line": line])

        let automatic = detached { loadAndRead(directory, .all, "all", into: engines) }
        let returned = wait(automatic, upTo: waitFirst)
        var first: [String: Any] = ["event": "default_first_wait", "returned": returned, "waited": rounded(now() - automatic.started)]
        if returned { first.merge(automatic.result) { mine, _ in mine } }
        emit(first)

        let placed = detached { loadAndRead(directory, .cpuAndGPU, "cpu_and_gpu", into: engines) }
        let back = wait(placed, upTo: placedCap)
        var second: [String: Any] = ["event": "placed", "returned": back, "default_still_waiting": automatic.end == nil]
        if back { second.merge(placed.result) { mine, _ in mine } }
        emit(second)

        let limit = now() + finalCap
        while now() < limit, automatic.end == nil { usleep(200_000) }
        var final: [String: Any] = ["event": "default_final", "returned": automatic.end != nil,
                                    "after": rounded((automatic.end ?? now()) - automatic.started)]
        if automatic.end != nil { final.merge(automatic.result) { mine, _ in mine } }
        emit(final)

        // ABBA, only when both engines loaded: A = .all, B = .cpuAndGPU, four blocks.
        if automatic.end != nil, back, let a = engines.all, let b = engines.gpu {
            var runs: [[String: Any]] = []
            for block in 0..<4 {
                for (name, engine) in [("all", a), ("cpu_and_gpu", b), ("cpu_and_gpu", b), ("all", a)] {
                    let seconds = (try? read(engine)["seconds"] as? Double) ?? nil
                    runs.append(["block": block, "units": name, "seconds": seconds ?? -1])
                }
            }
            emit(["event": "abba", "runs": runs])
        }
        emit(["event": "end"])
        exit(0)
    }
}
