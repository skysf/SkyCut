import Foundation
import SrtFlowCore

// MARK: - Running an export's ffmpeg: decoding in hardware first, once more in software when that went wrong
//
// Owns: the one or two runs of a plan's command. SkyCut's own HEVC motion movies are decoded in hardware
// (`VideoEditExportGraph.hardwareDecodedMovies`). ffmpeg repeats the last picture when the hardware fails on one and still ends well, so its
// lines are watched as they come: a run that failed, or whose hardware decoder did, is done again from the start without hardware, into the
// same temporary file. A failure of that run is the export's failure.
// Does not own: the command (`VideoEditExportGraph`), progress, Stop and delivery (`VideoEditExporter`).
// docs/architecture/web-motion-renderer.md, section 8.

@MainActor
enum VideoEditExportRun {
    /// `started` gets each process as it starts, for Stop.
    static func encode(_ plan: VideoEditExportGraph.Plan, executable: URL, cancellation: ExportCancellationToken,
                       started: (FFmpegProcess) -> Void, onProgress: @escaping @MainActor (FFmpegProgress) -> Void) async throws {
        func run(_ arguments: [String], watch: HardwareDecodingWatch?) async throws {
            let process = FFmpegProcess()
            started(process)
            try await process.run(executable: executable, arguments: arguments, workingDirectory: plan.workspace,
                                  onProgress: onProgress, onErrorLine: { watch?.read($0) })
        }
        guard let software = plan.softwareArguments else { return try await run(plan.arguments, watch: nil) }
        let watch = HardwareDecodingWatch()
        do {
            try await run(plan.arguments, watch: watch)
            guard watch.failed else { return }
        } catch FFmpegProcessError.exited(_, let log) where !log.contains("No space left on device") {
            // Whatever it was, the run without hardware decides; a full disk would only fill up again.
        }
        // Stop may fall between the two runs.
        if cancellation.isCancelled { throw CancellationError() }
        try await run(software, watch: nil)
    }
}

/// ffmpeg's own words for a hardware decoder that failed on a picture (8.1). A damaged clip decoded in software says none of these.
final class HardwareDecodingWatch: @unchecked Sendable {
    static let failures = ["hardware accelerator failed to decode", "Failed to transfer data to output frame"]
    private let lock = NSLock()
    private var seen = false

    func read(_ line: String) {
        guard HardwareDecodingWatch.failures.contains(where: line.contains) else { return }
        lock.lock()
        seen = true
        lock.unlock()
    }

    var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }
}
