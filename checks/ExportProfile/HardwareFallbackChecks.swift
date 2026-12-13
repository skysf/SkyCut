import Foundation
@testable import SrtFlow

// VideoEditExportRun: one run in hardware, one more in software when ffmpeg failed or said its hardware decoder did, never one after Stop or
// on a full disk. A shell script stands in for ffmpeg: it notes its arguments and behaves as told when it is given a hardware decoder.
@MainActor enum HardwareFallbackChecks {
    static func run(root: URL, require: (Bool, String) -> Void) async {
        let later = "i=0; while [ $i -lt 40 ]; do echo \"a later line $i\" >&2; i=$((i+1)); done; "
        let failedPicture = "echo '[hevc @ 0x1] hardware accelerator failed to decode picture' >&2; " + later + "exit 0"
        // The line arrives in two pieces, cut inside a Chinese character of the file's name.
        let cutInTwo = #"printf '[\344\270' >&2; sleep 0.2; printf '\255.mov] hardware accelerator failed to decode picture\n' >&2; exit 0"#
        let cases: [(name: String, hardware: String, software: String, runs: Int, error: String?)] = [
            ("a clean run", "exit 0", "exit 0", 1, nil),
            ("a picture the hardware failed on, buried under 40 later lines", failedPicture, "exit 0", 2, nil),
            ("a hardware decoder that can't be made", "echo 'Device creation failed' >&2; exit 1", "exit 0", 2, nil),
            ("both runs failing", "echo first >&2; exit 1", "echo second >&2; exit 1", 2, "second"),
            ("a full disk", "echo 'No space left on device' >&2; exit 1", "exit 0", 1, "No space left on device"),
            ("a full disk, buried under 40 later lines", "echo 'No space left on device' >&2; " + later + "exit 1", "exit 0", 1, "a later line 39"),
            ("the hardware's failure cut inside a character", cutInTwo, "exit 0", 2, nil),
            ("damaged footage", "echo '[h264 @ 0x1] error while decoding MB 3 4, bytestream -5' >&2; exit 0", "exit 0", 1, nil),
        ]
        for (index, item) in cases.enumerated() {
            let (runs, error) = await outcome(root.appendingPathComponent("fallback-\(index)"), hardware: item.hardware, software: item.software)
            require(runs.count == item.runs, "\(item.name): \(item.runs) run(s), got \(runs.count)")
            require(runs.first?.contains("-hwaccel videotoolbox") == true && runs.dropFirst().allSatisfy { !$0.contains("-hwaccel") },
                    "\(item.name): hardware first, software after (\(runs))")
            require((error == nil) == (item.error == nil) && (item.error.map { error?.contains($0) == true } ?? true),
                    "\(item.name): the error is the last run's (\(error ?? "none"))")
        }
        // Stop while the first run goes: nothing starts after it, whatever its lines said.
        let (runs, error) = await outcome(root.appendingPathComponent("fallback-stop"), hardware: failedPicture, software: "exit 0", stop: true)
        require(runs.count <= 1 && error == "stopped", "Stop during the first run starts no second one (\(runs.count) runs, \(error ?? "no error"))")
    }

    private static func outcome(_ folder: URL, hardware: String, software: String, stop: Bool = false) async -> (runs: [String], error: String?) {
        let script = folder.appendingPathComponent("ffmpeg.sh"), notes = folder.appendingPathComponent("runs.txt")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "#!/bin/sh\necho \"$*\" >> runs.txt\ncase \" $* \" in *\" -hwaccel \"*) \(hardware);; *) \(software);; esac\n"
                .write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch { return ([], "\(error)") }
        let plan = VideoEditExportGraph.Plan(arguments: ["-y", "-hwaccel", "videotoolbox", "-i", "/a.mov", "-i", "/b.mov", "out.mp4"],
                                             workspace: folder, totalDuration: 1, tempOutput: folder.appendingPathComponent("out.mp4"))
        let token = ExportCancellationToken()
        var failure: String?
        do {
            try await VideoEditExportRun.encode(plan, executable: script, cancellation: token, started: { _ in if stop { token.cancel() } }) { _ in }
        } catch is CancellationError {
            failure = "stopped"
        } catch { failure = error.localizedDescription }
        let runs = ((try? String(contentsOf: notes, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return (runs, failure)
    }
}
