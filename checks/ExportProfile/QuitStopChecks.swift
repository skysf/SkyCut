import Darwin
import Foundation
import SrtFlowCore
@testable import SrtFlow

// A normal Quit stops every ffmpeg SkyCut started and removes each job's own unfinished files, and nothing else
// (docs/bugfixes/2026-12-05-ffmpeg-outlives-skycut.md; docs/architecture/blocking-media-reads.md "ffmpeg never outlives
// SkyCut"). Every process here is one this check started; every file is in the check's own folders or its own SrtFlow-…
// folders in the temporary directory:
// - a run that honours SIGTERM ends with it; a run that ignores it (an ffmpeg stuck in its filter graph) gets SIGKILL after
//   the grace; an FFmpegProcess run is admitted and ends cancelled; the stop never hangs;
// - held files go only as what they are: a private file, a SrtFlow-… folder straight in the temporary directory, a claim still
//   the job's own. A sibling, a SrtFlow-… folder elsewhere, a link, a folder held as a private file, a claim whose file was
//   replaced, and a released hold all stay;
// - once quitting, nothing is admitted and an FFmpegProcess run ends cancelled without starting;
// - a real export stopped mid-encode: its ffmpeg ends, its workspace is gone, nothing reaches the export folder.
@MainActor enum QuitStopChecks {
    static func run(root: URL, ffmpeg: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        await signals(require: require)
        files(root: root.appendingPathComponent("quit-files", isDirectory: true), require: require)
        await refused(require: require)
        await realExport(root: root.appendingPathComponent("quit-export", isDirectory: true), ffmpeg: ffmpeg, project: project,
                         require: require)
    }

    /// SIGTERM first, SIGKILL for what ignores it, through the stop's own admission.
    private static func signals(require: (Bool, String) -> Void) async {
        let stop = FFmpegQuitStop()
        func start(_ script: String) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            if let ticket = stop.admit(process, stop: { if process.isRunning { process.terminate() } }) {
                process.terminationHandler = { _ in stop.exited(ticket) }
                if (try? process.run()) == nil { stop.exited(ticket) }
            }
            return process
        }
        let polite = start("exec /bin/sleep 20")
        // `trap '' TERM` is inherited through exec: the sleep ignores SIGTERM. Wait until both are the sleep (the shell has
        // set its trap and exec'd), so the stop never lands before the trap.
        let stubborn = start("trap '' TERM; exec /bin/sleep 20")
        guard await waited({
            stop.runningCount() == 2 && [polite, stubborn].allSatisfy { ProcessTable.record($0.processIdentifier)?.name == "sleep" }
        }) else { return require(false, "the quit check's two processes run") }
        let began = Date()
        let report = stop.stopRunning()
        let took = Date().timeIntervalSince(began)
        require(report.running == 2 && report.killed >= 1 && report.stillRunning == 0 && !polite.isRunning && !stubborn.isRunning,
                "the stop ends both runs: \(report)")
        // A finished process's status only (Foundation raises for one still running).
        require(!polite.isRunning && polite.terminationReason == .uncaughtSignal && polite.terminationStatus == SIGTERM,
                "a run that honours SIGTERM ends with it")
        require(!stubborn.isRunning && stubborn.terminationReason == .uncaughtSignal && stubborn.terminationStatus == SIGKILL,
                "a run that ignores SIGTERM gets SIGKILL after the grace")
        // Only that it never hangs (a loaded machine stretches the short sleeps): the bound is generous.
        require(took < FFmpegQuitStop.deadline + 5, "the stop does not hang: \(took) s")
        for process in [polite, stubborn] where process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }

        let own = FFmpegQuitStop()
        let process = FFmpegProcess(quitStop: own)
        let running = Task { try await process.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["20"], workingDirectory: nil) }
        guard await waited({ own.runningCount() == 1 }) else {
            process.cancel()
            return require(false, "an FFmpegProcess run is admitted")
        }
        let stopped = own.stopRunning()
        do {
            try await running.value
            require(false, "an FFmpegProcess run stopped by a quit must not finish")
        } catch FFmpegProcessError.cancelled {
            require(stopped.running == 1 && own.runningCount() == 0, "an FFmpegProcess run is stopped by a quit and ends cancelled")
        } catch {
            require(false, "an FFmpegProcess run stopped by a quit ends cancelled, not \(error)")
        }
    }

    /// Held files go only as what they are.
    private static func files(root: URL, require: (Bool, String) -> Void) {
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory
        let id = UUID().uuidString
        let ownFolder = temporary.appendingPathComponent("SrtFlow-QuitCheck-\(id)", isDirectory: true)
        let link = temporary.appendingPathComponent("SrtFlow-QuitCheckLink-\(id)")
        let own = root.appendingPathComponent(".own.partial.mp4"), sibling = root.appendingPathComponent("sibling.mp4")
        let elsewhere = root.appendingPathComponent("SrtFlow-NotTemporary", isDirectory: true)
        let linked = root.appendingPathComponent("linked", isDirectory: true)
        let folderAsFile = root.appendingPathComponent(".held-folder", isDirectory: true)
        let released = root.appendingPathComponent(".released.partial.mp4")
        defer { try? manager.removeItem(at: link); try? manager.removeItem(at: ownFolder) }
        do {
            for folder in [root, ownFolder, elsewhere, linked, folderAsFile] {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            for file in [own, sibling, released, ownFolder.appendingPathComponent("export-output.mp4"),
                         elsewhere.appendingPathComponent("keep"), linked.appendingPathComponent("keep")] {
                try Data("made by the quit check".utf8).write(to: file)
            }
            try manager.createSymbolicLink(at: link, withDestinationURL: linked)
            let claim = try ExclusivePlacement.scratch(in: root, stem: "claimed", pathExtension: "mp4")
            let replaced = try ExclusivePlacement.scratch(in: root, stem: "replaced", pathExtension: "mp4")
            // Something else took the claim's path since (its own file is gone): never the job's to remove.
            unlink(replaced.url.path)
            try Data("another file".utf8).write(to: replaced.url)
            let stop = FFmpegQuitStop()
            _ = stop.hold([.privateFile(own), .temporaryFolder(ownFolder), .claim(claim)])
            _ = stop.hold([.temporaryFolder(elsewhere), .temporaryFolder(link), .privateFile(folderAsFile), .claim(replaced)])
            stop.release(stop.hold([.privateFile(released)]))
            let report = stop.stopRunning()
            require(!manager.fileExists(atPath: own.path) && !manager.fileExists(atPath: ownFolder.path)
                    && !manager.fileExists(atPath: claim.url.path),
                    "a quit removes the jobs' own files: a private file, a SrtFlow-… temporary folder, a claim still theirs")
            require(manager.fileExists(atPath: sibling.path) && manager.fileExists(atPath: elsewhere.appendingPathComponent("keep").path)
                    && manager.fileExists(atPath: linked.appendingPathComponent("keep").path)
                    && (try? manager.destinationOfSymbolicLink(atPath: link.path)) != nil
                    && manager.fileExists(atPath: folderAsFile.path) && manager.fileExists(atPath: replaced.url.path)
                    && manager.fileExists(atPath: released.path),
                    "a quit leaves everything else: a sibling, a folder outside the temporary directory, a link and its target, a folder held as a file, a replaced claim, a released hold")
            require(report.removed == 3 && report.notRemoved == 4, "the stop counts what it removed and what it left: \(report)")
        } catch {
            require(false, "the quit check's files are made: \(error.localizedDescription)")
        }
    }

    /// Once quitting, nothing starts.
    private static func refused(require: (Bool, String) -> Void) async {
        let stop = FFmpegQuitStop()
        let report = stop.stopAll(deadline: 1)
        require(report.isEmpty && stop.admit(Process(), stop: {}) == nil, "once SkyCut is quitting, no ffmpeg is admitted")
        do {
            try await FFmpegProcess(quitStop: stop).run(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: [],
                                                        workingDirectory: nil)
            require(false, "a run after the quit stop must not start")
        } catch FFmpegProcessError.cancelled {
            require(stop.runningCount() == 0, "a run after the quit stop ends cancelled without starting")
        } catch {
            require(false, "a run after the quit stop ends cancelled, not \(error)")
        }
    }

    /// A real export stopped while ffmpeg encodes: the editor export's ffmpeg is one of the runs a quit stops.
    private static func realExport(root: URL, ffmpeg: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        let exporter = VideoEditExporter.shared
        let source = root.appendingPathComponent("source.mp4"), destination = root.appendingPathComponent("out", isDirectory: true)
        let state: TimelineState
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            // 30 s at 640×360: still encoding when the stop comes (it comes at the first progress).
            _ = try await ExportProfileRunner.run(ffmpeg, [
                "-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-f", "lavfi", "-i", "testsrc2=s=640x360:r=30",
                "-t", "30", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", source.path
            ], directory: root, log: root.appendingPathComponent("make.log"))
            let info = try await MediaProbe.probe(url: source, ffmpeg: ffmpeg).get()
            var timeline = TimelineState()
            timeline.canvasRatio = .wide16x9
            timeline.mainClips = [EditClip(sourceURL: source, sourceDuration: 30, timelineStart: 0, info: info)]
            state = timeline
        } catch {
            return require(false, "the quit check's export source is made: \(error.localizedDescription)")
        }
        guard await waited(seconds: 60, { !exporter.isExporting }) else { return require(false, "the exporter is free") }
        exporter.export(for: project, state: state, to: .newFile(folder: destination, stem: "quit", pathExtension: "mp4", number: 1),
                        subtitleStyle: .default, subtitleFontURL: nil)
        guard await waited(seconds: 60, { exporter.isExporting && exporter.progress > 0 }) else {
            return require(false, "the export is encoding when SkyCut quits: \(exporter.errorMessage ?? "no progress")")
        }
        let workspaces = FFmpegQuitStop.shared.heldNow().compactMap { file -> URL? in
            if case .temporaryFolder(let url) = file { return url }
            return nil
        }
        let report = FFmpegQuitStop.shared.stopRunning()
        require(workspaces.count == 1 && report.running == 1 && report.stillRunning == 0,
                "a quit stops the export's ffmpeg: \(report), held folders \(workspaces)")
        require(workspaces.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }, "a quit removes the export's workspace")
        require(await waited(seconds: 30, { !exporter.isExporting }), "the export stopped by a quit ends")
        require(exporter.errorMessage == nil && exporter.finishedURL == nil
                && ((try? FileManager.default.contentsOfDirectory(atPath: destination.path)) ?? ["?"]).isEmpty,
                "the stopped export ends quietly and writes nothing into the export folder")
    }

    private static func waited(seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }
}
