import AppKit
import AVFoundation
import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// 生产子进程收尾、导出计时、设置、排队/取消与 PNG 解码计数；无用户工程、云端请求或硬件编码依赖。
@main enum ExportProfileChecks {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        _ = isolatedRunDomain("com.srtflow.SrtFlow.exportprofilecheck")
        RememberedSettingsChecks.seedOldSettings()
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRTFLOW_EXPORT_PROFILE_CHECK_DIR"]!)
        let ffmpeg = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRTFLOW_FFMPEG"]!)
        // Before anything uses the Sky Studio account: it writes nothing under the login home (PlanChecks).
        PlanChecks.isolateAccount(root: root)
        var count = 0, failures = 0
        func require(_ condition: Bool, _ why: String) { count += 1; if !condition { failures += 1; print("FAIL: \(why)") } }
        do {
            RememberedSettingsChecks.run(require: require)
            try await FFmpegProcessChecks.run(root: root, require: require)
            await HardwareFallbackChecks.run(root: root, require: require)
            var base = VideoEncodeSettings.default
            base.crf = 21; base.hardwareQuality = 70; base.resolution = .fhd1080
            let unchanged = try AIExportOptions.parse(AIToolArguments([:]), base: base)
            require(unchanged.settings == base && unchanged.preset == "final", "formal defaults preserve every remembered setting")
            let hardware = try AIExportOptions.parse(AIToolArguments(["encoder": "hardware", "quality": "high"]), base: base)
            require(hardware.settings.encoder == .hardware && hardware.settings.hardwareQuality == 75 && hardware.settings.preset == base.preset,
                    "explicit hardware and quality reuse the existing mapping")
            let review = try AIExportOptions.parse(AIToolArguments(["preset": "quick_review"]), base: base)
            require(review.settings.encoder == .hardware && review.settings.hardwareQuality == 45 && review.settings.resolution == .hd720
                    && review.settings.audio.kbps == 128, "review has an explicit faster, smaller output contract")
            let override = try AIExportOptions.parse(AIToolArguments(["preset": "quick_review", "encoder": "software", "quality": "high", "resolution": "1080p"]), base: base)
            require(override.settings.encoder == .softwareCRF && override.settings.crf == 19 && override.settings.resolution == .fhd1080,
                    "explicit per-call overrides take priority over the review preset")
            do { _ = try AIExportOptions.parse(AIToolArguments(["encoder": "guess"]), base: base); require(false, "invalid encoder rejects") }
            catch { require(true, "invalid encoder rejects") }

            let clock = ExportTimings()
            clock.begin("queue")
            try await Task.sleep(nanoseconds: 30_000_000)
            clock.begin("preparation")
            try await Task.sleep(nanoseconds: 20_000_000)
            clock.finish()
            let frozen = clock.detail
            try await Task.sleep(nanoseconds: 10_000_000)
            require(clock.detail == frozen, "completed timing freezes instead of growing when polled")
            require(frozen["timings"]?["stages"]?["queue"]?.doubleValue ?? 0 >= 0.025, "queue is measured by an actual wait")

            let source = root.appendingPathComponent("source.mp4")
            MediaToolchain.shared.resolveIfNeeded()
            for _ in 0..<100 where MediaToolchain.shared.runtime == nil { try await Task.sleep(nanoseconds: 100_000_000) }
            require(MediaToolchain.shared.runtime != nil, "native video engine is required")
            let info = try await MediaProbe.probe(url: source, ffmpeg: ffmpeg).get()
            var state = TimelineState()
            state.canvasRatio = .wide16x9
            state.mainClips = [EditClip(sourceURL: source, sourceDuration: 2, timelineStart: 0, info: info)]
            state.shapes = [ShapeAnnotation(kind: .rectangle, timelineStart: 0.325, duration: 1.25)]
            let trace = ExportTimings()
            let plan = try await VideoEditExportGraph.plan(state: state, settings: .default, subtitleStyle: .default,
                subtitleFontURL: nil, output: root.appendingPathComponent("decoder.mp4"), watermark: nil,
                phase: { trace.begin($0) })
            defer { try? FileManager.default.removeItem(at: plan.workspace) }
            var verbose = plan.arguments
            verbose[verbose.firstIndex(of: "-loglevel")! + 1] = "debug"
            let log = try await ExportProfileRunner.run(ffmpeg, verbose, directory: plan.workspace, log: root.appendingPathComponent("decoder.log"))
            var inputs: [String] = []
            for index in plan.arguments.indices where plan.arguments[index] == "-i" { inputs.append(plan.arguments[index + 1]) }
            let png = inputs.firstIndex { $0 == "shape0.png" }!
            let marker = "Input stream #\(png):0 (video):"
            let decoded = log.components(separatedBy: "\n").first { $0.contains(marker) && $0.contains("frames decoded") } ?? ""
            require(decoded.contains("1 frames decoded"), "a static overlay is decoded exactly once: \(decoded)")
            require(!plan.arguments.contains("-loop"), "static PNGs do not use repeated demuxer decoding")
            require(trace.detail["timings"]?["stages"]?["overlay_render"]?.doubleValue ?? 0 > 0,
                    "real raster work is connected to the overlay timing stage")
            var animated = state
            var animation = ClipAnimation()
            animation.centerX = KeyframeTrack(keys: [Keyframe(time: 0, value: 0.5), Keyframe(time: 2, value: 0.51)])
            animated.mainClips[0].animation = animation
            let prerenderTrace = ExportTimings()
            let prepared = try await VideoEditExportGraph.plan(state: animated, settings: .default, subtitleStyle: .default,
                subtitleFontURL: nil, output: root.appendingPathComponent("animated.mp4"), watermark: nil,
                phase: { prerenderTrace.begin($0) })
            prerenderTrace.finish()
            require(prerenderTrace.detail["timings"]?["stages"]?["prerender"]?.doubleValue ?? 0 > 0,
                    "actual AVFoundation animation prerender is connected to its measured stage")
            try FileManager.default.removeItem(at: prepared.workspace)

            let project = OpenProjects.shared.primary
            project.newProject(); project.documentURL = root.appendingPathComponent("profile.skycut")
            project.restoreTimeline(state); project.effectiveUndoManager!.removeAllActions()
            let remembered = VideoEditExporter.shared.settings
            // AI editing on every plan (2026-12-11): every tool gets past the router under every licence, and the first export after
            // launch decides its watermark from a settled licence. First, while the account is as fresh as after a launch.
            print("PLAN: every tool on every plan, the first export's watermark"); fflush(stdout)
            let planStarted = Date()
            await PlanChecks.run(root: root, project: project, require: require)
            print("PLAN: done in \(Int(Date().timeIntervalSince(planStarted))) s"); fflush(stdout)
            // One-click Connect on the real account (2026-12-11): a Connect in progress is unsettled for AI calls, the promote,
            // generations.
            print("CONNECT: readiness during a Connect, the promote and generations on the real account"); fflush(stdout)
            await ConnectAccountChecks.run(root: root, project: project, require: require)
            // 可靠占住现成队列，避免两秒小片在下一次字体 await 期间已经导完，排队断言变成竞速。
            let holding = AIJobs.shared.start(.export, progress: { nil }, cancel: {})
            AIWorkQueue.shared.submit(.export, jobID: holding.id) {}
            let first = try await AIExportTools.export(AIToolArguments(["path": .string(root.appendingPathComponent("formal.mp4").path), "encoder": "software"]), project)
            let second = try await AIExportTools.export(AIToolArguments(["path": .string(root.appendingPathComponent("review.mp4").path), "preset": "quick_review", "encoder": "software"]), project)
            let secondID = second.payload["job_id"]!.stringValue!
            let queued = AIJobs.shared.json(AIJobs.shared.job(secondID)!)
            require(queued["status"] == "queued" && queued["phase"] == "queue" && queued["timings"] != nil,
                    "queued get_job exposes measured queue timing")
            let third = try await AIExportTools.export(AIToolArguments(["path": .string(root.appendingPathComponent("cancel.mp4").path)]), project)
            let cancelled = AIJobs.shared.job(third.payload["job_id"]!.stringValue!)!
            AIJobs.shared.cancel(cancelled)
            let cancelledJSON = AIJobs.shared.json(cancelled)
            require(cancelled.status == .cancelled && cancelledJSON["timings"]?["complete"] == true
                    && !FileManager.default.fileExists(atPath: root.appendingPathComponent("cancel.mp4").path), "queued cancellation freezes its timing without creating a video")
            AIJobs.shared.finish(holding, .done)
            for id in [first.payload["job_id"]!.stringValue!, secondID] {
                let job = AIJobs.shared.job(id)!
                for _ in 0..<4 where job.status == .running { await AIJobs.shared.wait(for: job, seconds: 30) }
                let result = try await AIExportTools.job(AIToolArguments(["job_id": .string(id)]))
                require(job.status == .done, "real export completes: \(job.message ?? "")")
                let detail = result.payload
                require(detail["timings"]?["complete"] == true && detail["timings"]?["stages"]?["video_encode"]?.doubleValue ?? 0 > 0,
                        "completed get_job retains actual encoding stage time")
                let stages = detail["timings"]?["stages"]?.objectValue ?? [:]
                let sum = stages.values.compactMap(\.doubleValue).reduce(0, +)
                require(abs(sum - (detail["timings"]?["total_seconds"]?.doubleValue ?? -1)) < 0.02,
                        "phase totals are mutually exclusive and account for the full elapsed time")
                let file = URL(fileURLWithPath: detail["path"]!.stringValue!)
                let delivered = try await MediaProbe.probe(url: file, ffmpeg: ffmpeg).get()
                let width = id == secondID ? 1280 : 1920
                require(Int(delivered.displaySize.width) == width && detail["video"]?["width"] == .number(Double(width)),
                        "reported dimensions match the actual formal/review file")
                require(detail["export_settings"]?["video_codec"] == "libx264" && detail["export_settings"]?["crf"] == .number(id == secondID ? 27 : Double(remembered.crf)),
                        "result reports the exact applied encoder and quality")
                let lookahead = RememberedSettingsChecks.lookahead(in: file)
                require(id == secondID || detail["export_settings"]?["software_preset"] == "medium" && lookahead == "40",
                        "a film is encoded with medium, in the file as in the report (looked \(lookahead ?? "?") frames ahead)")
            }
            // The export panel's folder window and destination never wait on the main thread (2026-11-18 case).
            print("DESTINATION: folder window, destination checks, delivery"); fflush(stdout)
            await FileChooserChecks.run(require: require)
            await FileWindowsChecks.run(require: require)
            for _ in 0..<600 where VideoEditExporter.shared.isExporting { try await Task.sleep(nanoseconds: 50_000_000) }
            await DestinationChecks.run(root: root, state: state, project: project, require: require)
            // export_video's folder: made, checked and listed off the main thread, refused before any job (2026-11-19 case).
            print("AI EXPORT FOLDER: made, checked, refused off the main thread"); fflush(stdout)
            await AIExportFolderChecks.run(root: root, project: project, require: require)
            // Parallel AI exports never share a name; nothing that appears after a listing is replaced (2026-11-19 case).
            print("EXPORT TARGETS: one name per export, never replacing"); fflush(stdout)
            await ExportTargetChecks.run(root: root, ffmpeg: ffmpeg, project: project, require: require)
            // The export panel writes the file it checked and asked about (2026-11-19 case).
            print("PANEL TARGET: the file checked, asked about and written is one"); fflush(stdout)
            await PanelTargetChecks.run(root: root, project: project, require: require)
            // ...and its subtitle files replace only what the replace question named (2026-11-19 case).
            print("SUBTITLE PANEL: one replace decision per file"); fflush(stdout)
            await SubtitlePanelChecks.run(root: root, require: require)
            // Compress / Burn In never overwrite or delete a file that is not the job's own (2026-11-19 case).
            print("ENCODE QUEUE: one name per job, ffmpeg writes only the job's own file"); fflush(stdout)
            await EncodeQueueChecks.run(root: root, ffmpeg: ffmpeg, project: project, require: require)
            // A normal Quit stops every ffmpeg and removes only the jobs' own unfinished files; the launch sweep ends only
            // orphaned SkyCut ffmpeg, on processes this check started (2026-12-05 case).
            print("QUIT STOP: every ffmpeg stopped, only the jobs' own files removed"); fflush(stdout)
            await QuitStopChecks.run(root: root, ffmpeg: ffmpeg, project: project, require: require)
            print("ORPHAN SWEEP: only orphaned SkyCut ffmpeg, re-read before each signal"); fflush(stdout)
            let fixtures = root.appendingPathComponent("orphans", isDirectory: true)
            try OrphanSweepChecks.makeFixtures(at: fixtures)
            OrphanSelectionChecks.run(fixtures: fixtures, require: require)
            await OrphanSweepChecks.run(fixtures: fixtures, require: require)
            // ...and never wait on a drive on the main thread to name their files (2026-11-19 case).
            print("ENCODE OFF MAIN: names and folders looked at off the main thread"); fflush(stdout)
            await EncodeOffMainChecks.run(root: root, input: source, project: project, require: require)
            // ...nor to look at the files the AI names, or to read and write subtitle files (2026-11-19 case).
            print("ENCODE INPUTS OFF MAIN: named files looked at, read and written off the main thread"); fflush(stdout)
            await EncodeInputsOffMainChecks.run(root: root, input: source, project: project, require: require)
            // A Burn In subtitle's unsaved edits are asked about before anything drops them (2026-11-28 case).
            print("SUBTITLE EDITS: asked before a video's ✕, Clear Finished or another file drops them"); fflush(stdout)
            await SubtitleEditsChecks.run(root: root, source: source, require: require)
            // ...and the editor's Export As writes only the subtitle it was pressed for, unedited (2026-11-28 case).
            print("SUBTITLE EXPORT: Replace writes only the subtitle Export As was pressed for"); fflush(stdout)
            await SubtitleExportChecks.run(root: root, source: source, require: require)
            require(project.state == state && !project.effectiveUndoManager!.canUndo && VideoEditExporter.shared.settings == remembered,
                    "exports preserve project, undo stack and remembered formal quality")
        } catch { failures += 1; print("FAIL: \((error as? AIToolError)?.message ?? error.localizedDescription)") }
        PlanChecks.removeScratch()
        print("Export profile: \(count) assertions, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
