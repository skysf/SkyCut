import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// PlanChecks step 3: calls that wait in the account step while Sky Studio holds its answer (see PlanChecks for the whole order).
@MainActor enum PlanHoldChecks {
    static func run(root: URL, primary: VideoEditProject, stopping: VideoEditProject, require: (Bool, String) -> Void) async {
        for preset in ["final", "quick_review"] { await proOnItsWay(root: root, preset: preset, require: require) }
        await keptFromTheStart(root: root, require: require)
        await stopWhileHeld(stopping, require: require)
        await swappedWhileHeld(root: root, primary: primary, require: require)
    }

    /// A free answer in force (a day left) and Sky Studio answering Pro on an ask already on its way (a Pro just bought): the
    /// first export waits for it in the account step and has no watermark.
    private static func proOnItsWay(root: URL, preset: String, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, exporter = VideoEditExporter.shared
        await freeInForce()
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        let asked = PlanSkyStudio.meAsked
        let ask = Task { @MainActor in await account.refresh() }
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }, "\(preset): an ask is on its way (held)")
        let path = root.appendingPathComponent("plan-pro-\(preset).mp4")
        let call = Task { @MainActor in
            await PlanRouter.call(.exportVideo, ["path": .string(path.path), "preset": .string(preset), "encoder": "software"], session: "plan-primary")
        }
        let early = await PlanRouter.until(seconds: 1) { exporter.isExporting }
        require(!early, "\(preset): while the free answer is in force and Pro is on its way, export_video waits (nothing exported)")
        PlanSkyStudio.hold(false)
        await ask.value
        let started = await call.value
        require(!started.failed && started.payload?["watermark"] == nil && account.license.plan == .pro,
                "\(preset): the first export after Pro was bought has no watermark: \(started.text.prefix(300))")
        let finished = await PlanRouter.finished(started, session: "plan-primary")
        require(finished?["status"] == "done" && finished?["watermark"] == nil && !exporter.watermarked,
                "\(preset): it finishes without the watermark, as its answers say: \(finished?.encodedString().prefix(300) ?? "no job")")
    }

    /// The watermark is decided when the export starts and kept for its job: a free export that sees Pro land before its file is
    /// delivered (held there) still says, when done, what it was started with; a queued one says it is decided when it starts, and
    /// starts on Pro.
    private static func keptFromTheStart(root: URL, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, exporter = VideoEditExporter.shared
        await freeInForce()
        PlanDeliveryGate.hold(true)
        ExportDelivery.beforeMoveForChecks = { PlanDeliveryGate.waitWhileHeld() }
        defer { ExportDelivery.beforeMoveForChecks = nil }
        let path = root.appendingPathComponent("plan-kept.mp4")
        let started = await PlanRouter.call(.exportVideo, ["path": .string(path.path), "preset": "quick_review", "encoder": "software"],
                                            session: "plan-primary")
        let note = started.payload?["watermark"]?.stringValue
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        await account.refresh()
        require(account.license.plan == .pro && exporter.isExporting, "Pro lands while the free export is still on its way")
        PlanDeliveryGate.hold(false)
        let finished = await PlanRouter.finished(started, session: "plan-primary")
        require(note?.contains("http://127.0.0.1/plan-check/skycut/pro") == true && finished?["watermark"]?.stringValue == note && exporter.watermarked,
                "the finished job says the watermark it was started with, not one from the later Pro licence: "
                    + "\(note ?? "none") / \(finished?["watermark"]?.stringValue ?? "none")")

        await freeInForce()
        let holding = AIJobs.shared.start(.export, progress: { nil }, cancel: {})
        _ = AIWorkQueue.shared.submit(.export, jobID: holding.id) {}
        let queuedPath = root.appendingPathComponent("plan-queued.mp4")
        let queued = await PlanRouter.call(.exportVideo, ["path": .string(queuedPath.path), "preset": "quick_review", "encoder": "software"],
                                           session: "plan-primary")
        require(queued.payload?["status"] == "queued" && queued.payload?["watermark"]?.stringValue == WatermarkDecision.decidedAtStart,
                "a queued export says its watermark is decided when it starts: \(queued.text.prefix(300))")
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        await account.refresh()
        AIJobs.shared.finish(holding, .done)
        let after = await PlanRouter.finished(queued, session: "plan-primary")
        require(after?["status"] == "done" && after?["watermark"] == nil && !exporter.watermarked,
                "it starts on the Pro licence of that moment: no watermark: \(after?.encodedString().prefix(300) ?? "no job")")
    }

    /// Stop pressed on the project while add_voiceover (a Sky Studio voice) waits in the account step for /me: refused once the
    /// answer lands, nothing asked of Sky Studio but /me (no catalogue, quote or job: no charge), nothing on the timeline.
    private static func stopWhileHeld(_ project: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        await expiredAnswer()
        let others = PlanSkyStudio.others.count, before = project.state
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        let asked = PlanSkyStudio.meAsked
        let call = Task { @MainActor in
            await PlanRouter.call(.addVoiceover, ["project": .string(project.shortID), "lines": [["text": "Hello there."]],
                                                  "voice": "gemini:Kore"], session: "plan-stop")
        }
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }, "add_voiceover waits for /me in the account step")
        AISession.shared.round(for: project).stop()
        PlanSkyStudio.hold(false)
        let answer = await call.value
        require(answer.failed && answer.text.contains("pressed Stop") && account.license.basis == .server,
                "Stop pressed while the call waited refuses it: \(answer.text.prefix(300))")
        require(PlanSkyStudio.others.count == others && project.state == before,
                "nothing but /me was asked of Sky Studio and nothing landed: \(PlanSkyStudio.others.dropFirst(others))")
    }

    /// The main window's project replaced (the user opened another project there) while export_video waits in the account step:
    /// refused by its arrival check once the answer lands (AICallArrival); nothing is exported from the new one.
    private static func swappedWhileHeld(root: URL, primary: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, exporter = VideoEditExporter.shared
        // The session owns the main window's project with this content (as after any call of its own on it).
        let session = "plan-primary", original = primary.state, originalURL = primary.documentURL
        AIProjectSessions.shared.own(primary, session: session, client: "PlanCheck")
        await freeInForce()
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        let asked = PlanSkyStudio.meAsked
        let ask = Task { @MainActor in await account.refresh() }
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }, "an ask is on its way (held)")
        let path = root.appendingPathComponent("plan-swapped.mp4")
        let call = Task { @MainActor in
            await PlanRouter.call(.exportVideo, ["path": .string(path.path), "preset": "quick_review", "encoder": "software"], session: session)
        }
        try? await Task.sleep(for: .milliseconds(300))
        let token = AIProjectSessions.shared.stamp(primary).token
        primary.newProject()
        primary.documentURL = root.appendingPathComponent("plan-swapped.skycut")
        primary.restoreTimeline(original)
        require(AIProjectSessions.shared.stamp(primary).token != token, "the main window holds another project now")
        PlanSkyStudio.hold(false)
        await ask.value
        let answer = await call.value
        require(answer.failed && answer.text.contains("another project was opened in") && !exporter.isExporting
                    && !FileManager.default.fileExists(atPath: path.path),
                "the call is refused at its replaced project; nothing exported: \(answer.text.prefix(300))")
        primary.newProject()
        primary.documentURL = originalURL
        primary.restoreTimeline(original)
        primary.effectiveUndoManager?.removeAllActions()
    }

    /// A free answer in force for a day, nothing on its way.
    private static func freeInForce() async {
        PlanSkyStudio.hold(false)
        PlanSkyStudio.answer = .me(plan: "free", watermark: true)
        await SkyStudioAccount.shared.refresh()
    }

    /// An answer that has run out (a second after it came), so a call that needs the plan asks /me again before it goes on.
    private static func expiredAnswer() async {
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false, validFor: 1)
        await SkyStudioAccount.shared.refresh()
        try? await Task.sleep(for: .milliseconds(1_200))
    }
}

/// Holds an export's file before it is delivered (ExportDelivery.beforeMoveForChecks runs on the delivery queue), so the licence
/// can change while the export is still on its way.
enum PlanDeliveryGate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = false

    static func hold(_ value: Bool) { lock.withLock { held = value } }

    /// On the delivery queue: waits (at most 30 s) until released.
    static func waitWhileHeld() {
        let deadline = Date().addingTimeInterval(30)
        while lock.withLock({ held }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    }
}
