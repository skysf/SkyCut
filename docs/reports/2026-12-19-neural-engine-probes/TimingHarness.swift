import AppKit
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Neural Engine plan N1's quiet half and N3's look before / after (docs/reports/2026-12-19-neural-engine-probes.md).
// Linked against one App build by run-timing.sh (49fbc507 for "before", the branch for "after"; `-D NEURAL_AFTER` for the
// latter), in an isolated test bundle, on a background project of synthetic clips. Modes:
//   normal: the operations the budgets are set from, each once to warm up and three times timed: a 12-frame timeline look,
//           a 24-shot look (shots=true, its scan cached), a 24-frame text_scan, a 30-frame subject focus (its 30 samples).
//   look:   one warm-up and three timed 12-frame timeline looks (the ABBA runs).
// Prints one JSON object a line with wall seconds; no paths.

@main enum NeuralTiming {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process
        let domain = Bundle.main.bundleIdentifier ?? ""
        guard domain.hasPrefix("com.srtflow.SrtFlow.neuraltiming.") else { fatalError("Timing requires the isolated test bundle") }
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        setbuf(stdout, nil)
        _ = NSApplication.shared
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["NEURAL_TIMING_DIR"]!).standardizedFileURL
        let mode = CommandLine.arguments.dropFirst().first ?? "normal"
        do {
            let fixture = try await Fixture(folder: folder)
            switch mode {
            case "look": try await timeLooks(fixture)
            default: try await timeNormal(fixture)
            }
        } catch {
            print("{\"error\": \"\(error)\"}")
            exit(1)
        }
        exit(0)
    }

    @MainActor static func timeLooks(_ fixture: Fixture) async throws {
        var coverage: [String] = []
        let warm = try await timed {
            let result = try await fixture.look(["times": twelve()])
            coverage.append(result.payload["vision_coverage"].map { $0.encodedString() } ?? "-")
        }
        var times: [Double] = []
        for _ in 0..<3 {
            times.append(try await timed {
                let result = try await fixture.look(["times": twelve()])
                coverage.append(result.payload["vision_coverage"].map { $0.encodedString() } ?? "-")
            })
        }
        report("look12", times)
        print("{\"warm_up\": \(rounded(warm)), \"vision_coverage\": [\(coverage.joined(separator: ", "))]}")
    }

    @MainActor static func timeNormal(_ fixture: Fixture) async throws {
        let shots: JSONValue = ["shots": true, "file": .string(fixture.shotsFile.path)]
        let scan: JSONValue = ["text_scan": true, "file": .string(fixture.shotsFile.path)]
        let first = try await timed { _ = try await fixture.look(shots) }
        print("{\"operation\": \"shots_first_call_with_scan\", \"seconds\": \(rounded(first))}")
        for (name, arguments) in [("look12", ["times": twelve()] as JSONValue), ("shots24", shots), ("text_scan24", scan)] {
            _ = try await fixture.look(arguments)
            var times: [Double] = []
            for _ in 0..<3 { times.append(try await timed { _ = try await fixture.look(arguments) }) }
            report(name, times)
        }
        let clip = fixture.subjectClip
        _ = await subjectSamples(clip)
        var times: [Double] = []
        var count = 0
        for _ in 0..<3 { times.append(await timed { count = await subjectSamples(clip) }) }
        report("subject30 (\(count) samples)", times)
    }

    @MainActor static func subjectSamples(_ clip: EditClip) async -> Int {
        #if NEURAL_AFTER
        return await AIPictureProbe.subjectSamples(of: clip).samples.count
        #else
        return await AIPictureProbe.subjectSamples(of: clip).count
        #endif
    }

    static func twelve() -> JSONValue { .array((0..<12).map { .number(2 + Double($0) * 3.5) }) }

    @MainActor static func timed(_ work: () async throws -> Void) async rethrows -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        try await work()
        return ProcessInfo.processInfo.systemUptime - start
    }

    static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    static func report(_ name: String, _ times: [Double]) {
        let sorted = times.sorted()
        let list = times.map { String(rounded($0)) }.joined(separator: ", ")
        print("{\"operation\": \"\(name)\", \"seconds\": [\(list)], \"median\": \(rounded(sorted[sorted.count / 2]))}")
    }
}

@MainActor struct Fixture {
    let project: VideoEditProject
    let shotsFile: URL
    let subjectClip: EditClip

    init(folder: URL) async throws {
        shotsFile = folder.appendingPathComponent("shots.mp4")
        let subjectFile = folder.appendingPathComponent("subject.mp4")
        let shotsInfo = try await MediaProbe.probe(url: shotsFile, ffmpeg: nil).get()
        let subjectInfo = try await MediaProbe.probe(url: subjectFile, ffmpeg: nil).get()
        let projects = folder.appendingPathComponent("projects-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        guard let created = OpenProjects.shared.newProject(savingAs: projects.appendingPathComponent("timing.skycut"), placement: .background) else {
            throw AIToolError(OpenProjects.shared.failure ?? "Could not create the timing project")
        }
        var state = TimelineState()
        state.mainMagnet = false
        state.mainClips.append(EditClip(sourceURL: shotsFile, sourceStart: 0, sourceDuration: shotsInfo.duration, timelineStart: 0, info: shotsInfo))
        created.restoreTimeline(state)
        project = created
        subjectClip = EditClip(sourceURL: subjectFile, sourceStart: 0, sourceDuration: 15, timelineStart: 0, info: subjectInfo)
    }

    func look(_ arguments: JSONValue) async throws -> AIToolResult {
        let context = AICallContext(session: "timing", client: "NeuralTiming", project: project.shortID, stopsWith: project.shortID)
        return try await AICallContext.$current.withValue(context) { try await AILookTool.look(AIToolArguments(arguments), project) }
    }
}
