import Combine
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanExportChecks, the encode queue: another export holds it (a job that does nothing until finished), export_video queues
// behind it with the snapshot its line took, something changes, then the queue goes on and the export starts.
@MainActor enum PlanExportQueue {
    static func run(_ at: Place, require: (Bool, String) -> Void) async {
        await licence(at, from: .me(plan: "free", watermark: true), to: .me(plan: "pro", watermark: false), logo: false, require: require)
        await licence(at, from: .me(plan: "pro", watermark: false), to: .me(plan: "free", watermark: true), logo: true, require: require)
        await videoKept(at, require: require)
        await soundKept(at, require: require)
        await checkingAtTheStart(at, require: require)
        await runsOutAtTheStart(at, require: require)
    }

    private static func holdQueue() -> AIJobs.Job {
        let holding = AIJobs.shared.start(.export, progress: { nil }, cancel: {})
        _ = AIWorkQueue.shared.submit(.export, jobID: holding.id) {}
        return holding
    }

    /// The licence changed while the export is queued: its answer says the watermark is decided when it starts, and the file has
    /// the logo of the licence at that moment.
    private static func licence(_ at: Place, from: PlanSkyStudio.Answer, to: PlanSkyStudio.Answer, logo: Bool,
                                require: (Bool, String) -> Void) async {
        let name = "plan-queue-\(at.preset)-\(logo ? "to-free" : "to-pro")"
        await PlanExport.settle(from)
        let holding = holdQueue()
        let queued = await PlanRouter.call(.exportVideo, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session)
        await PlanExport.settle(to)
        AIJobs.shared.finish(holding, .done)
        let outcome = await PlanExport.outcome(await PlanRouter.finished(queued, session: PlanExport.session))
        require(queued.payload?["status"] == "queued" && queued.payload?["watermark"]?.stringValue == WatermarkDecision.decidedAtStart
                    && outcome.status == "done" && outcome.hasVideo && (outcome.watermark != nil) == logo
                    && outcome.logo.map { ($0 > 0) == logo } == true,
                "\(at.preset): \(logo ? "Pro → free" : "free → Pro") while queued: decided when it starts, the file "
                    + "\(logo ? "has" : "has no") logo: \(queued.text.prefix(200)) / \(outcome)")
    }

    /// The project turned sound-only while the export is queued: the video snapshot is delivered (free: with the logo).
    private static func videoKept(_ at: Place, require: (Bool, String) -> Void) async {
        let name = "plan-queue-\(at.preset)-video-kept"
        await PlanExport.settle(.me(plan: "free", watermark: true))
        let holding = holdQueue()
        let queued = await PlanRouter.call(.exportVideo, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session)
        at.pictures.restoreTimeline(at.states.sound)
        AIJobs.shared.finish(holding, .done)
        let outcome = await PlanExport.outcome(await PlanRouter.finished(queued, session: PlanExport.session))
        at.pictures.restoreTimeline(at.states.video)
        require(queued.payload?["status"] == "queued" && outcome.status == "done" && outcome.hasVideo && outcome.path?.hasSuffix(".mp4") == true
                    && outcome.watermark != nil && outcome.logo.map { $0 > 0 } == true,
                "\(at.preset): the project turned sound-only while queued: the video snapshot is delivered, with the free logo: \(outcome)")
    }

    /// The project turned to video while a sound-only export is queued, and the account being checked when it starts: the sound
    /// snapshot is delivered (it needs no account).
    private static func soundKept(_ at: Place, require: (Bool, String) -> Void) async {
        let name = "plan-queue-\(at.preset)-sound-kept"
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        let holding = holdQueue()
        let queued = await PlanRouter.call(.exportVideo, PlanExport.arguments(at.root, name, at.preset, at.voice), session: PlanExport.session)
        at.voice.restoreTimeline(at.states.video)
        let ask = await PlanExport.checking()
        AIJobs.shared.finish(holding, .done)
        let outcome = await PlanExport.outcome(await PlanRouter.finished(queued, session: PlanExport.session))
        await PlanExport.release(ask)
        at.voice.restoreTimeline(at.states.sound)
        require(queued.payload?["status"] == "queued" && queued.payload?["watermark"] == nil && outcome.status == "done" && !outcome.hasVideo
                    && outcome.path?.hasSuffix(".m4a") == true && outcome.watermark == nil,
                "\(at.preset): the project turned to video while a sound-only export was queued, the account being checked at its "
                    + "start: the sound snapshot is delivered: \(outcome)")
    }

    /// The account being checked when the encode starts: the job fails with the retry details and writes nothing; the user's file
    /// at the path keeps its bytes; the name it reserved ("… 2") is freed, so the next export to the same path gets it.
    private static func checkingAtTheStart(_ at: Place, require: (Bool, String) -> Void) async {
        let name = "plan-queue-\(at.preset)-checking"
        let base = at.root.appendingPathComponent(name + ".mp4")
        let bytes = Data("The user's own film (\(at.preset)).".utf8)
        try? bytes.write(to: base)
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        let holding = holdQueue()
        let queued = await PlanRouter.call(.exportVideo, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session)
        let reserved = queued.payload?["path"]?.stringValue
        let ask = await PlanExport.checking()
        AIJobs.shared.finish(holding, .done)
        let job = queued.payload?["job_id"]?.stringValue.flatMap { AIJobs.shared.job($0) }
        let failed = await PlanRouter.until(seconds: 10) { job?.status == .failed }
        let answer = await PlanRouter.call(.getJob, ["job_id": .string(job?.id ?? "")], session: PlanExport.session).payload
        let written = reserved.map { FileManager.default.fileExists(atPath: $0) } ?? true
        require(reserved != nil && reserved != base.path && failed && answer?["status"] == "failed" && answer?["code"] == "account_checking"
                    && answer?["retry_after"] == 2 && !written && (try? Data(contentsOf: base)) == bytes && !VideoEditExporter.shared.isExporting,
                "\(at.preset): the account being checked when the encode starts: the job fails with the retry details and writes no "
                    + "file; the file already at the path keeps its bytes: \(answer?.encodedString().prefix(300) ?? "no job")")
        await PlanExport.release(ask)
        let again = await PlanRouter.call(.exportVideo, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session)
        let outcome = await PlanExport.outcome(await PlanRouter.finished(again, session: PlanExport.session))
        require(again.payload?["path"]?.stringValue == reserved && outcome.status == "done" && outcome.hasVideo
                    && (try? Data(contentsOf: base)) == bytes,
                "\(at.preset): its name was freed: the next export to the same path gets it, and the user's file still keeps its "
                    + "bytes: \(again.text.prefix(200))")
    }

    /// The Pro answer runs out while the encode starts: the exporter's `owner` observer holds the start (after the job's licence
    /// was taken, before the exporter asks WatermarkPolicy) until past `valid_until`. The job keeps the one licence result it took
    /// when it started (PR #603 review round 4): Pro, no logo, no note; it never takes the watermark from a second, later look.
    private static func runsOutAtTheStart(_ at: Place, require: (Bool, String) -> Void) async {
        let name = "plan-queue-\(at.preset)-runs-out", exporter = VideoEditExporter.shared
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        let holding = holdQueue()
        let queued = await PlanRouter.call(.exportVideo, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session)
        await PlanExport.settle(.me(plan: "pro", watermark: false, validFor: 3))
        let runsOut = Date().addingTimeInterval(3.3)
        let past = exporter.$owner.dropFirst().sink { _ in
            let left = runsOut.timeIntervalSinceNow
            if left > 0 { Thread.sleep(forTimeInterval: left) }
        }
        AIJobs.shared.finish(holding, .done)
        let outcome = await PlanExport.outcome(await PlanRouter.finished(queued, session: PlanExport.session))
        past.cancel()
        let ranOut = SkyStudioAccount.shared.license.basis == .expired
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        require(queued.payload?["status"] == "queued" && ranOut && outcome.status == "done" && outcome.hasVideo && outcome.watermark == nil
                    && outcome.logo == 0,
                "\(at.preset): the Pro answer ran out while the encode started: the job keeps the licence it took at its start (no logo, "
                    + "no note): \(outcome)")
    }

    /// The encode queue free, the account checked just as the encode starts (the destination's look held while it changes): the
    /// export_video call itself answers account_checking, writes nothing and frees its name.
    static func refusedAsItStarts(root: URL, pictures: VideoEditProject, require: (Bool, String) -> Void) async {
        await PlanExport.settle(.me(plan: "pro", watermark: false))
        let path = root.appendingPathComponent("plan-refused-at-start.mp4")
        var drive = ExportDestinationProbe.FileSystem.live
        drive.kind = { url in
            PlanGate.destination.waitWhileHeld()
            return ExportDestinationProbe.FileSystem.live.kind(url)
        }
        PlanGate.destination.hold(true)
        let arguments = AIToolArguments(.object(["path": .string(path.path), "preset": "quick_review", "encoder": "software"]))
        let call = Task { @MainActor () -> AIToolError? in
            do {
                _ = try await AIExportTools.export(arguments, pictures, destination: ExportDestinationProbe(fileSystem: drive))
                return nil
            } catch let error as AIToolError {
                return error
            } catch {
                return AIToolError(String(describing: error))
            }
        }
        try? await Task.sleep(for: .milliseconds(300))
        let ask = await PlanExport.checking()
        PlanGate.destination.hold(false)
        let refused = await call.value
        require(refused?.details["code"] == "account_checking" && refused?.details["retry_after"] == 2
                    && !FileManager.default.fileExists(atPath: path.path) && !VideoEditExporter.shared.isExporting,
                "the queue free, the account being checked as the encode starts: export_video answers account_checking itself, "
                    + "nothing written: \(refused?.message ?? "it went on")")
        await PlanExport.release(ask)
        let again = await PlanRouter.call(.exportVideo, ["project": .string(pictures.shortID), "path": .string(path.path),
                                                         "preset": "quick_review", "encoder": "software"], session: PlanExport.session)
        _ = await PlanRouter.finished(again, session: PlanExport.session)
        require(again.payload?["path"]?.stringValue == path.path, "its name was freed for the next export: \(again.text.prefix(200))")
    }
}
