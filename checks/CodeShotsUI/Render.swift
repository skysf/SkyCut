import AppKit
import SwiftUI
import SrtFlowCore
@testable import SrtFlowShared
@testable import SrtFlow

// Off-screen pictures of the code shots' UI (scripts/render-code-shots.sh; code-shots plan section 11), from sample values
// only, before any of its logic: moment ticks and a part seam on a code shot's block with tied items under it, at two zooms
// and with each hover's bubble; the web-motion inspector with the shot's moments and its two lines; and the AI banner's
// receipt with every new kind of row. In en / zh-Hans / es, forest and classic on dark, with one contact sheet per language
// and look. Only images, no verdicts.
//
// The receipts' counts stand in for what the receipt will count from its moments section (plan commit 11: each tied item off
// its moment, each item no longer on one, each shot drawn with a simpler method): they are staged as frame-rate findings, which
// no row lists, so the header reads as it will.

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
                        "6-inspector-moments-only", "7-receipt-moments", "8-receipt-more", "9-receipt-rest"]

    @MainActor private static func render(to out: URL, work: URL) async throws {
        let (state, clips) = try CodeShotsScene.state(media: work.appendingPathComponent("media", isDirectory: true))
        guard let project = OpenProjects.shared.newProject(savingAs: work.appendingPathComponent("One Second.skycut"), placement: .background)
        else { throw AIToolError("could not create the scene: \(OpenProjects.shared.failure ?? "unknown")") }
        project.restoreTimeline(state)
        project.effectiveUndoManager?.removeAllActions()
        _ = project.saveNow()
        guard let shot = project.state.clip(with: clips.shot.id) else { throw AIToolError("the scene lost its code shot") }
        let receipts = try ["7-receipt-moments", "8-receipt-more", "9-receipt-rest"].map { try receiptScene($0, work: work, state: state) }

        try await everyLook { look, language in
            func file(_ name: String) -> URL { out.appendingPathComponent("\(name)-\(language.rawValue)-\(look).png") }
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 120), to: file("1-timeline"))
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 120, hover: "moment"), to: file("2-hover-moment"))
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 120, hover: "follower"), to: file("3-hover-follower"))
            try await Snapshot.take(CodeShotsScene.view(clips, project: project, pps: 40), to: file("4-timeline-zoomed-out"))
            for (name, notes) in [("5-inspector", allNotes), ("6-inspector-moments-only", CodeShotNotes(moments: allNotes.moments))] {
                try await Snapshot.take(
                    WebMotionInspectorSection(project: project, clip: shot, notes: notes)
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

    /// Every line: four moments (the last inside the 5.875 s render, trimmed out of the 5.4 s piece), the part an earlier version
    /// keeps, a simpler method.
    static let allNotes = CodeShotNotes(
        moments: [.init(name: "crack", time: 1.1, shown: true), .init(name: "shatter", time: 2.4, shown: true),
                  .init(name: "settle", time: 4.6, shown: true), .init(name: "after_the_long_shatter_echo", time: 5.6, shown: false)],
        earlier: [.init(from: 0, to: 2.96)], method: MotionMethodNote(why: .graphicsMemory))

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
        let (spots, needsLook) = staged(name)
        var receipt = ReceiptRender.receipt(changes: 6, spots: spots, more: name == "7-receipt-moments" ? 1 : 0)
        receipt.frameRate = (0..<needsLook).map {
            FrameRateMismatch(clip: "stand-in \($0)", file: "", at: SourceSpan(start: 0, end: 1), frameRate: 24, projectFrameRate: 24)
        }
        let shown = RoundReceiptStore.Shown(round: key, receipt: receipt, after: project.state)
        return ReceiptRender.Scene(name: name, project: project, stage: { RoundReceiptStore.of(project).show(shown) })
    }

    /// The rows each receipt shows (every new kind and reason at least once), and how many of them need a look.
    private static func staged(_ name: String) -> ([[(SpotReason, Double)]], Int) {
        switch name {
        case "7-receipt-moments":
            return ([[(.steppedDown(track: "V2"), 257)], [(.offMoment("shatter", why: .linkageOff), 259.4)],
                     [(.nearMoment("land"), 262.1)], [(.moment("shatter", .moved), 259.6), (.drawnAgain(track: "V2"), 257)]], 3)
        case "8-receipt-more":
            return ([[(.offMoment("shatter", why: .voiceOverVoice), 12)], [(.offMoment("crack", why: .beforeStart), 0.3)],
                     [(.moment("spark", .new), 15.2)], [(.moment("land", .gone), 18)]], 2)
        default:
            return ([[(.offMoment("settle", why: .otherSystem), 30.5)], [(.moment("settle", .hidden), 33)],
                     [(.drawnAgain(track: "V3"), 35)]], 1)
        }
    }
}
