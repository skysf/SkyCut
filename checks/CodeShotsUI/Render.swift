import AppKit
import SwiftUI
import SrtFlowCore
@testable import SrtFlowShared
@testable import SrtFlow

// Off-screen pictures of the code shots' UI (scripts/render-code-shots.sh; code-shots plan section 11), from the records the
// timeline keeps (a shot's moments, recipe and method, the items' ties: the blocks and the inspector make their marks and lines
// from them): moment ticks and a part seam on a code shot's block with tied items under it, at two zooms and with each hover's
// bubble; the web-motion inspector with the shot's moments and its two lines; and the AI banner's receipt with every new kind of
// row, each receipt carrying the moments section its rows come from, so its counts are the receipt's own. In en / zh-Hans / es,
// forest and classic on dark, with one contact sheet per language and look. Only images, no verdicts.

@main enum CodeShotsRender {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        let domain = isolatedRunDomain("com.srtflow.SrtFlow.codeshotsrender")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        NSApplication.shared.setActivationPolicy(.accessory)
        let environment = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: environment["SRTFLOW_CODE_SHOTS_RENDER_OUT"]!)
        let work = URL(fileURLWithPath: environment["SRTFLOW_CODE_SHOTS_RENDER_WORK"]!, isDirectory: true)
        do {
            try await render(to: out, work: work)
        } catch {
            print("FAIL: code shots render: \(error)")
            exit(1)
        }
        print("PASS: rendered the code shots' UI in en, zh-Hans and es (forest, classic dark) to \(out.path)")
        exit(0)
    }

    static let names = ["1-timeline", "2-hover-moment", "3-hover-follower", "4-timeline-zoomed-out", "5-inspector",
                        "6-inspector-moments-only", "7-receipt-moments", "8-receipt-more", "9-receipt-rest", "10-receipt-ties"]

    @MainActor private static func render(to out: URL, work: URL) async throws {
        let (state, clips) = try CodeShotsScene.state(media: work.appendingPathComponent("media", isDirectory: true))
        guard let project = OpenProjects.shared.newProject(savingAs: work.appendingPathComponent("One Second.skycut"), placement: .background)
        else { throw AIToolError("could not create the scene: \(OpenProjects.shared.failure ?? "unknown")") }
        project.restoreTimeline(state)
        project.effectiveUndoManager?.removeAllActions()
        _ = project.saveNow()
        let receipts = try ["7-receipt-moments", "8-receipt-more", "9-receipt-rest", "10-receipt-ties"].map { try receiptScene($0, work: work, state: state) }

        try await everyLook { look, language in
            func file(_ name: String) -> URL { out.appendingPathComponent("\(name)-\(language.rawValue)-\(look).png") }
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 120), to: file("1-timeline"))
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 120, hover: "moment"), to: file("2-hover-moment"))
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 120, hover: "follower"), to: file("3-hover-follower"))
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 40), to: file("4-timeline-zoomed-out"))
            for (name, id) in [("5-inspector", clips.shot.id), ("6-inspector-moments-only", clips.plainShot.id)] {
                // The clip as the project holds it now: motion recovery points it at the project's own movie name first, and an
                // inspector made from an older copy would say the motion changed.
                try await settled(project)
                guard let clip = project.state.clip(with: id) else { throw AIToolError("the scene lost its code shots") }
                try await Snapshot.take(
                    WebMotionInspectorSection(project: project, clip: clip)
                        .padding(14)
                        .frame(width: 252, alignment: .topLeading)
                        .background(AppThemePalette.current.panel),
                    to: file(name), looksKey: true)
            }
            for receipt in receipts {
                // Again before each picture, once the last one's popover has gone (as the versions render does).
                try await Task.sleep(nanoseconds: 300_000_000)
                receipt.stage()
                try await Snapshot.take(AIActivityDetails(project: receipt.project) {}, to: file(receipt.name), looksKey: true)
            }
            try PictureSheet.make(names.map(file), to: file("sheet"), title: "Code shots: \(language.rawValue), \(look)")
        }
        for receipt in receipts { _ = OpenProjects.shared.close(receipt.project) }
        _ = OpenProjects.shared.close(project)
    }

    /// Waits (at most 20 s) until no motion recovery runs for the project, as the motion checks do (`WebMotionActivity`).
    @MainActor static func settled(_ project: VideoEditProject) async throws {
        let key = "recovery:\(project.documentGeneration)", deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if WebMotionActivity.claim(key) {
                WebMotionActivity.release(key)
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw AIToolError("motion recovery kept running for the scene")
    }

    /// Runs `body` in each look (forest; classic on a dark system) and app language.
    @MainActor static func everyLook(_ body: (String, AppLanguage) async throws -> Void) async throws {
        for (look, theme, dark) in [("forest", AppTheme.forest, false), ("classic-dark", AppTheme.classic, true)] {
            AppThemeStore.shared.setTheme(theme)
            // Only this process's appearance (as checks/ThemeSwitch does): the user's system setting is not touched.
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for language in [AppLanguage.english, .simplifiedChinese, .spanish] {
                AppLanguageStore.shared.language = language
                try await body(look, language)
            }
        }
    }

    // MARK: The receipts

    /// Its own headless project whose AI round just ended, with a staged receipt of the new kinds of rows.
    @MainActor private static func receiptScene(_ name: String, work: URL, state: TimelineState) throws -> ReceiptRender.Scene {
        guard let project = OpenProjects.shared.newProject(savingAs: work.appendingPathComponent("\(name).skycut"), placement: .background)
        else { throw AIToolError("could not create \(name): \(OpenProjects.shared.failure ?? "unknown")") }
        project.restoreTimeline(state)
        project.effectiveUndoManager?.removeAllActions()
        _ = project.saveNow()
        let round = ReceiptRender.finishedRound(project, changes: 6, byHand: false)
        let key = RoundReceiptStore.Round(id: round.id, generation: project.documentGeneration)
        let (spots, moments) = staged(name)
        // Six changes in all, as the rows' moments count some of them (EditReceipt.counts).
        var receipt = ReceiptRender.receipt(changes: 6 - moments.changedCount, spots: spots, more: name == "7-receipt-moments" ? 1 : 0)
        receipt.moments = moments
        let shown = RoundReceiptStore.Shown(round: key, receipt: receipt, after: project.state)
        return ReceiptRender.Scene(name: name, project: project, stage: { RoundReceiptStore.of(project).show(shown) })
    }

    /// The rows each receipt shows (every new kind and reason at least once), and the moments section they come from (its counts
    /// are the receipt's).
    private static func staged(_ name: String) -> ([[(SpotReason, Double)]], ReceiptMoments) {
        var moments = ReceiptMoments()
        func off(_ moment: String, _ why: SpotReason.OffMoment, _ at: Double) -> OffMomentItem {
            OffMomentItem(item: "item", kind: "clip", shot: "shot", moment: moment, offBy: 0.4, at: at, why: why.rawValue)
        }
        func drawn(_ track: String, _ at: Double, stepped: Bool) -> DrawnShot {
            DrawnShot(shot: "shot", track: track, at: SourceSpan(start: at, end: at + 5), why: stepped ? nil : .anotherMethod,
                      used: stepped ? "webgl2" : nil, wanted: stepped ? "webgpu" : nil)
        }
        switch name {
        case "7-receipt-moments":
            moments.steppedDown = [drawn("V2", 257, stepped: true)]
            moments.offMoment = [off("shatter", .linkageOff, 259.4)]
            moments.nearMoment = [NearMomentItem(item: "item", kind: "text", shot: "shot", moment: "land", was: 262.5, now: 262.1)]
            moments.moved = [MovedMoment(shot: "shot", moment: "shatter", from: 259.4, to: 259.6)]
            moments.drawnAgain = [drawn("V2", 257, stepped: false)]
            return ([[(.steppedDown(track: "V2"), 257)], [(.offMoment("shatter", why: .linkageOff), 259.4)],
                     [(.nearMoment("land"), 262.1)], [(.moment("shatter", .moved), 259.6), (.drawnAgain(track: "V2"), 257)]], moments)
        case "8-receipt-more":
            moments.offMoment = [off("shatter", .voiceOverVoice, 12), off("crack", .beforeStart, 0.3)]
            moments.appeared = [PlacedMoment(shot: "shot", moment: "spark", at: 15.2)]
            moments.gone = [PlacedMoment(shot: "shot", moment: "land", at: 18)]
            return ([[(.offMoment("shatter", why: .voiceOverVoice), 12)], [(.offMoment("crack", why: .beforeStart), 0.3)],
                     [(.moment("spark", .new), 15.2)], [(.moment("land", .gone), 18)]], moments)
        case "10-receipt-ties":
            func tie(_ moment: String, _ change: TieChange.Change, _ at: Double) -> TieChange {
                TieChange(item: "item", kind: "text", change: change, shot: "shot", moment: moment, at: at)
            }
            moments.ties = [tie("shatter", .made, 12.4), tie("land", .removed, 15.2), tie("settle", .changed, 33)]
            return (moments.ties.map { [(.tie($0.moment, $0.change), $0.at)] }, moments)
        default:
            moments.offMoment = [off("settle", .otherSystem, 30.5)]
            moments.notShown = [PlacedMoment(shot: "shot", moment: "settle", at: 33)]
            moments.drawnAgain = [drawn("V3", 35, stepped: false)]
            return ([[(.offMoment("settle", why: .otherSystem), 30.5)], [(.moment("settle", .hidden), 33)],
                     [(.drawnAgain(track: "V3"), 35)]], moments)
        }
    }
}
