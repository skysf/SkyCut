import AppKit
import SwiftUI
@testable import SrtFlow

// Off-screen pictures of Clean Up Motion Files… (scripts/render-motion-cleanup.sh) in en / zh-Hans / es: the dialog for a film alone in its folder, one
// beside another film with the box off and on, beside several, with nothing to delete and with a project file that can't be read; the bar over
// the preview in each state at 430 and 900 points; both themes. The production views, fed sample numbers. Only images, no verdicts: the
// behaviour is pinned by scripts/check-motion-placement.sh (cleanup).
@main enum MotionCleanupRender {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        let domain = isolatedRunDomain("com.srtflow.SrtFlow.motioncleanuprender")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        NSApplication.shared.setActivationPolicy(.accessory)
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRTFLOW_MOTION_CLEANUP_RENDER_OUT"]!)
        do {
            for language in [AppLanguage.english, .simplifiedChinese, .spanish] {
                AppLanguageStore.shared.language = language
                for theme in AppTheme.allCases {
                    AppThemeStore.shared.setTheme(theme)
                    try await render("\(language.rawValue)-\(theme.rawValue)", to: out, everything: theme == AppTheme.allCases.first)
                }
            }
        } catch {
            print("FAIL: motion clean-up render: \(error)")
            exit(1)
        }
        print("PASS: rendered the motion clean-up dialog and bar in en, zh-Hans and es to \(out.path)")
        exit(0)
    }

    @MainActor private static func render(_ suffix: String, to out: URL, everything: Bool) async throws {
        func file(_ name: String) -> URL { out.appendingPathComponent("\(name)-\(suffix).png") }
        let project = OpenProjects.shared.primary
        func dialog(_ name: String, _ survey: WebMotionCleanup.Survey?, both: Bool = false, problem: String? = nil) async throws {
            try await Snapshot.take(WebMotionCleanupSheet(project: project, sample: survey, includesOthers: both, problem: problem).appTheme(), to: file(name), looksKey: true)
        }
        try await dialog("dialog-alone", survey(others: 0))
        try await dialog("dialog-shared-off", survey(others: 1))
        try await dialog("dialog-shared-on", survey(others: 1), both: true)
        if everything {
            var changed = survey(others: 3)
            changed.changed = true
            try await dialog("dialog-several", changed)
            try await dialog("dialog-nothing", survey(others: 0, movies: 0))
            try await dialog("dialog-unreadable", nil, problem: String(
                format: L10n("“%@” in the same folder can’t be read, so SkyCut can’t tell which movies it uses. Nothing was deleted."), "海底一天 2.skycut"))
        }
        let cleaned = WebMotionFilesStatus.Cleaned(movies: 33, seconds: 235, bytes: 8_060_000_000, isEveryMotion: true)
        for (name, width) in [("narrow", 430), ("wide", 900)] as [(String, CGFloat)] {
            let states: [(String, (WebMotionFilesStatus) -> Void)] = [
                ("cleaned", { $0.show(cleaned: cleaned) }),
                ("running", { $0.show(cleaned: cleaned); $0.show(run: .init(done: 11, total: 33, secondsLeft: 170)) }),
                ("stopped", { $0.show(cleaned: .init(movies: 21, seconds: 170, bytes: 5_100_000_000, isEveryMotion: false)) }),
                ("failed", { $0.show(cleaned: .init(movies: 1, seconds: 9, bytes: 210_000_000, isEveryMotion: false))
                    $0.show(failure: .init(movies: 1, reason: L10n("There isn’t enough disk space."))) }),
            ]
            let bars = VStack(spacing: 10) {
                ForEach(states, id: \.0) { _, set in
                    let status = WebMotionFilesStatus()
                    let _ = set(status)
                    WebMotionFilesBar(project: project, status: status).frame(width: width)
                }
            }
            try await Snapshot.take(bars.appTheme(), to: file("bar-\(name)"), looksKey: true)
        }
    }

    /// Four of the film's motions, and in its folder `others` films that share two of them.
    private static func survey(others count: Int, movies total: Int = 33) -> WebMotionCleanup.Survey {
        let prints = (0..<total).map { String(format: "%064x", $0) }
        let folder = URL(fileURLWithPath: "/tmp/Film/SkyCut/Motion", isDirectory: true)
        let movies = Dictionary(uniqueKeysWithValues: prints.map { print in
            (print, WebMotionFolderUse.Movie(url: folder.appendingPathComponent("motion-\(print).mov"), bytes: 436_000_000,
                                             mark: .init(cleanedAt: Date(), bytes: 120_000_000, seconds: 7.2), file: WebMotionFolderUse.FileID.of(URL(fileURLWithPath: "/bin/ls"))!))
        })
        let names = ["海底一天 - 竖版", "Trailer", "Teaser 2"]
        return .init(project: URL(fileURLWithPath: "/tmp/Film/Film.skycut"), folder: folder, movies: movies, mine: Set(prints.prefix(26)), motions: Set(prints),
                     others: (0..<count).map { .init(url: URL(fileURLWithPath: "/tmp/Film/\(names[$0]).skycut"), movies: Set(prints.suffix(17 - $0)),
                                                     motions: Set(prints.suffix(17 - $0))) }, ordinary: [])
    }
}
