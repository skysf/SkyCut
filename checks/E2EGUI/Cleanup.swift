import AppKit
import AVFoundation
import Darwin
import SwiftUI
import SrtFlowWebMotionKit
@testable import SrtFlow

// Press Clean Up in the real dialog, see the export panel refuse, then press Render Again in the real bar over the preview
// (docs/architecture/web-motion-renderer.md, section 17). Two motions rendered by the real helper, two films in one folder that share one of them,
// both with their editor open behind everything: the space is only free once every preview and timeline has let go of the deleted files, and
// the pictures come back in both films although only one asks.
@MainActor enum MotionCleanupGUI {
    static func check(_ project: VideoEditProject, beside second: VideoEditProject, page: String) async throws {
        ProjectFileFinder.spotlightForChecks = { [] }   // not this Mac's films
        defer { ProjectFileFinder.spotlightForChecks = nil }
        var frames = 0
        for (index, ink) in ["#DE18B0", "#20BC48"].enumerated() {
            let record = WebMotionClipRecord(page: page, parametersJSON: try WebMotionParameters.canonical(["ink": .string(ink)]), name: "Plate \(index + 1)",
                                             duration: 0.5, hitTime: 0.25, width: 320, height: 180, fps: 24)
            frames += WebMotionRequest.frameCount(duration: record.duration, fps: record.fps)
            _ = try await WebMotionActions.place(record: record, at: Double(index), project: project)
            if index == 0 { _ = try await WebMotionActions.place(record: record, at: 0, project: second) }
        }
        project.effectiveUndoManager?.removeAllActions()
        guard second.saveNow(), project.saveNow(), let file = project.documentURL else { throw CheckFailure("The film to clean up was not saved") }
        let movies = project.state.allClips.map(\.sourceURL), status = WebMotionFilesStatus.of(project)
        func there() -> Int { movies.filter { FileManager.default.fileExists(atPath: $0.path) }.count }
        guard movies.count == 2, there() == 2 else { throw CheckFailure("The film needs two rendered motions: \(movies)") }
        for film in [project, second] {
            OpenProjects.shared.showWindow(for: film, inFront: false)
            guard let editor = OpenProjects.shared.window(of: film) else { throw CheckFailure("The film's editor did not open") }
            editor.ignoresMouseEvents = true
        }
        try await poll("the previews to show the movies") { shown(in: project) == Set(movies) && shown(in: second) == [movies[0]] }

        let dialog = try CheckWindow(WebMotionCleanupSheet(project: project), width: 440, height: 300)
        defer { dialog.close() }
        _ = try await dialog.text("Frees now")
        _ = try await dialog.text("less than a minute")
        guard there() == 2 else { throw CheckFailure("The dialog deleted something before anybody clicked") }
        try await dialog.click("Also clean up")
        try await dialog.click("Clean Up")
        do {
            try await dialog.wait("Clean Up to delete both movies and the bar to know it") { there() == 0 && status.cleaned?.movies == 2 && status.isShown }
        } catch { throw CheckFailure("\(error). Movies left \(there()), the project says “\(project.notice ?? "nothing")”, the bar \(String(describing: status.cleaned))") }
        try await poll("the editors to let go of the deleted movies, which frees the space") { openMovies().isEmpty && shown(in: project).isEmpty && shown(in: second).isEmpty }
        guard WebMotionFilesStatus.of(second).cleaned?.movies == 1 else { throw CheckFailure("The second film's bar doesn't know its movie is gone") }
        guard try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().appendingPathComponent("SkyCut/Motion").path)
            .filter({ $0.hasSuffix(".cleaned") }).count == 2, project.state.allClips.count == 2, project.effectiveUndoManager?.canUndo != true else {
            throw CheckFailure("The film lost more than its movies, or they left no marks")
        }

        let exporter = VideoEditExporter.shared
        let panel = try CheckWindow(VideoEditExportSheet(project: project, exporter: exporter), width: 420, height: 560)
        defer { panel.close() }
        // V1 is empty in this film, which keeps Export disabled: a clip of black, so that only the motions are missing.
        project.perform { $0.mainClips = [EditClip(sourceURL: movies[0].deletingPathExtension().appendingPathExtension("html"), sourceDuration: 2)] }
        try await panel.clickLowest("Export")
        _ = try await panel.text("The motion files were cleaned up")
        guard !exporter.isExporting else { throw CheckFailure("The export started although the motions have no picture") }

        let bar = try CheckWindow(WebMotionFilesBar(project: project, status: status), width: 700, height: 60)
        defer { bar.close() }
        _ = try await bar.text("The motion files were cleaned up")
        try await bar.click("Render Again")
        let watch = WebMotionHelperProcess.Watch()
        let wait = Duration.seconds(2 * (WebMotionLimits.standard(frames: frames / 2).total + watch.grace + watch.teardownGrace) + 10)
        try await bar.wait("Render Again to bring both movies back and the bar to go", timeout: wait) { there() == 2 && !status.isShown }
        // Not only the files: they are exactly the ones from before, so nothing in the project changed, and the preview has to notice by itself.
        try await poll("both previews to show the movies again") {
            shown(in: project) == Set(movies) && shown(in: second) == [movies[0]] && !WebMotionFilesStatus.of(second).isShown
        }
        for film in [project, second] {
            guard await film.flushToFile() == .saved else { throw CheckFailure("A film was not saved before its window goes") }
            OpenProjects.shared.moveToBackground(film)
        }
        print("GUI motion clean-up: cleaned a film in the dialog, the editor let go of the files, the export panel refused, Render Again in the bar brought them back")
    }

    private static func poll(_ condition: String, until reached: @MainActor () -> Bool) async throws {
        let started = ContinuousClock.now
        while !reached() {
            guard ContinuousClock.now < started + CheckWindow.controlTimeout else { throw CheckFailure("Timed out waiting for \(condition): \(openMovies())") }
            try await Task.sleep(for: .milliseconds(50))
        }
        note("Condition met after \(ContinuousClock.now - started) (\(condition))")
    }

    /// The motion movies the preview's player has on its tracks.
    private static func shown(in project: VideoEditProject) -> Set<URL> {
        let tracks = (project.clock.player.currentItem?.asset as? AVComposition)?.tracks(withMediaType: .video) ?? []
        return Set(tracks.flatMap(\.segments).compactMap(\.sourceURL).filter { $0.path.contains("/SkyCut/Motion/") })
    }

    /// The motion movies this process holds open, deleted ones included.
    private static func openMovies() -> [String] {
        let pid = getpid(), bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / MemoryLayout<proc_fdinfo>.stride)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, bytes)
        return list.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { open in
            var info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(pid, open.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { return nil }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return path.hasSuffix(".mov") && path.contains("/SkyCut/Motion/") ? path : nil
        }
    }
}
