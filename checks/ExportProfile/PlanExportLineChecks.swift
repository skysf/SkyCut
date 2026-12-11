import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanExportChecks, the project's line: export_video sent through a router whose line for the project is held; something
// changes while the call waits there; then the line goes on, and the call takes its snapshot (AIExportTools.snapshot) and starts.
@MainActor enum PlanExportLine {
    static func run(_ at: Place, require: (Bool, String) -> Void) async {
        await videoToSound(at, require: require)
        await soundToVideo(at, require: require)
        await licence(at, from: .me(plan: "free", watermark: true), to: .me(plan: "pro", watermark: false), logo: false, require: require)
        await licence(at, from: .me(plan: "pro", watermark: false), to: .me(plan: "free", watermark: true), logo: true, require: require)
    }

    /// The call waits in its project's line while `change` runs; then the line goes on. The call's start answer.
    private static func behindTheLine(_ project: VideoEditProject, _ arguments: [String: JSONValue], session: String,
                                      change: () async -> Void) async -> PlanRouter.Reply {
        let lines = AICallLines()
        let router = AIToolRouter(lines: lines)
        let held = lines.join(["project:" + project.shortID], tool: "hold", session: "plan-line-holder", client: "PlanCheck")
        await lines.waitForTurn(held)
        let call = Task { @MainActor in await PlanRouter.call(.exportVideo, arguments, session: session, router: router) }
        try? await Task.sleep(for: .milliseconds(200))
        await change()
        held.letGo()
        return await call.value
    }

    /// A video turned sound-only while the export waits in its line, and the account being checked: it goes through as sound.
    private static func videoToSound(_ at: Place, require: (Bool, String) -> Void) async {
        let name = "plan-line-\(at.preset)-to-sound"
        var ask: Task<Void, Never>?
        let started = await behindTheLine(at.pictures, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session) {
            at.pictures.restoreTimeline(at.states.sound)
            ask = await PlanExport.checking()
        }
        let outcome = await PlanExport.outcome(await PlanRouter.finished(started, session: PlanExport.session))
        if let ask { await PlanExport.release(ask) }
        at.pictures.restoreTimeline(at.states.video)
        require(!started.failed && outcome.status == "done" && !outcome.hasVideo && outcome.path?.hasSuffix(".m4a") == true
                    && outcome.watermark == nil,
                "\(at.preset): turned sound-only while it waited in its project's line, the account being checked: delivered as "
                    + "sound: \(started.text.prefix(200)) / \(outcome)")
    }

    /// Sound-only turned to video while the export waits in its line, and the account being checked: account_checking before
    /// the claim, nothing written.
    private static func soundToVideo(_ at: Place, require: (Bool, String) -> Void) async {
        let name = "plan-line-\(at.preset)-to-video"
        let owner = AIProjectSessions.shared.owner(of: at.voice)?.session, jobs = PlanRouter.jobCounter()
        var ask: Task<Void, Never>?
        let started = await behindTheLine(at.voice, PlanExport.arguments(at.root, name, at.preset, at.voice), session: PlanExport.session) {
            at.voice.restoreTimeline(at.states.video)
            ask = await PlanExport.checking()
        }
        let written = ["mp4", "m4a"].contains { FileManager.default.fileExists(atPath: at.root.appendingPathComponent("\(name).\($0)").path) }
        let claimed = AIProjectSessions.shared.owner(of: at.voice)?.session != owner || PlanRouter.jobCounter() != jobs + 1
        if let ask { await PlanExport.release(ask) }
        at.voice.restoreTimeline(at.states.sound)
        require(started.failed && started.payload?["code"] == "account_checking" && started.payload?["retry_after"] == 2 && !written && !claimed,
                "\(at.preset): turned to video while it waited in its project's line, the account being checked: account_checking "
                    + "before the claim (no job), no file: \(started.text.prefix(240))")
    }

    /// The licence changed while the export waits in its line: the file has the logo of the licence when it starts.
    private static func licence(_ at: Place, from: PlanSkyStudio.Answer, to: PlanSkyStudio.Answer, logo: Bool,
                                require: (Bool, String) -> Void) async {
        let name = "plan-line-\(at.preset)-\(logo ? "to-free" : "to-pro")"
        await PlanExport.settle(from)
        let started = await behindTheLine(at.pictures, PlanExport.arguments(at.root, name, at.preset, at.pictures), session: PlanExport.session) {
            await PlanExport.settle(to)
        }
        let said = started.payload?["watermark"]?.stringValue
        let outcome = await PlanExport.outcome(await PlanRouter.finished(started, session: PlanExport.session))
        require(!started.failed && outcome.status == "done" && outcome.hasVideo && (said != nil) == logo && outcome.watermark == said
                    && outcome.logo.map { ($0 > 0) == logo } == true,
                "\(at.preset): \(logo ? "Pro → free" : "free → Pro") while it waited in its project's line: the file "
                    + "\(logo ? "has" : "has no") logo, as its start and finish answers say: \(said ?? "no note") / \(outcome)")
    }
}
