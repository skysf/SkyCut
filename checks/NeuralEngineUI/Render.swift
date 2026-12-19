import AppKit
import SwiftUI
@testable import SrtFlow

// Off-screen pictures of the Neural Engine's UI (scripts/render-neural-engine.sh; Neural Engine plan section 8.3), from
// sample values only: no monitor, no restart. Settings › General › Neural Engine in every state (normal, checking, seen busy a few
// seconds after opening, slow, stuck, unknown with the service idle or not running, the AI's request, waiting for the password, and
// each outcome of a restart);
// the toolbar pill after the update pill; its popover (stuck, the AI's request, also with nothing to restart, unknown, waiting,
// restarted, failed, SkyCut can't tell, no slot left). Each pair of state and outcome is one the App can show. In en /
// zh-Hans / es, forest and classic on dark, with one contact sheet per language and look. Only images, no verdicts.

@main enum NeuralEngineRender {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        let domain = isolatedRunDomain("com.srtflow.SrtFlow.neuralenginerender")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        NSApplication.shared.setActivationPolicy(.accessory)
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRTFLOW_NEURAL_ENGINE_RENDER_OUT"]!)
        do {
            try await render(to: out)
        } catch {
            print("FAIL: Neural Engine render: \(error)")
            exit(1)
        }
        print("PASS: rendered the Neural Engine's UI in en, zh-Hans and es (forest, classic dark) to \(out.path)")
        exit(0)
    }

    /// A sample report: SkyCut's wait began `wait` seconds before the render.
    static func report(_ state: NeuralEngineStatusReport.State, _ unavailable: [NeuralEngineStatusReport.Ability] = [.pictureRecognition],
                       wait: Double = 12 * 60, service: NeuralEngineStatusReport.Service = .busy(minutes: 125),
                       restart: NeuralEngineStatusReport.Restart = .none, asked: Bool = false, unproven: [NeuralEngineStatusReport.Ability] = [],
                       noSlot: Bool = false) -> NeuralEngineStatusReport {
        NeuralEngineStatusReport(state: state, since: state == .normal ? nil : Date().addingTimeInterval(-wait),
                                 unavailable: state == .normal ? [] : unavailable, longestWait: state == .normal ? 0 : wait,
                                 service: service, restart: restart, requestedByAI: asked, unproven: unproven, noSlotLeft: noSlot)
    }

    static let settings: [(String, NeuralEngineStatusReport)] = [
        ("settings-1-normal", report(.normal, service: .idle)),
        ("settings-2-checking", report(.normal, service: .notRead)),
        ("settings-2b-busy-just-seen", report(.normal, service: .busy(minutes: 0))),
        ("settings-3-slow", report(.slow, wait: 3 * 60, service: .busy(minutes: 25))),
        ("settings-4-stuck", report(.stuck, [.pictureRecognition, .soundLabels])),
        ("settings-5-unknown-idle", report(.unknown, wait: 14 * 60, service: .idle)),
        ("settings-6-unknown-not-running", report(.unknown, [.voices], wait: 11 * 60, service: .notRunning)),
        ("settings-7-asked-by-ai", report(.stuck, asked: true)),
        ("settings-8-waiting-for-password", report(.stuck, restart: .waitingForPassword)),
        ("settings-9-restarted-checking", report(.normal, service: .notRunning, restart: .stopped(checking: true), unproven: [.pictureRecognition])),
        ("settings-10-still-ending", report(.stuck, restart: .stillEnding)),
        ("settings-11-cancelled", report(.stuck, restart: .cancelled)),
        ("settings-12-target-gone", report(.normal, service: .notRunning, restart: .targetGone, unproven: [.pictureRecognition])),
        ("settings-13-not-verified", report(.stuck, restart: .notVerified)),
        ("settings-14-failed", report(.stuck, service: .unreadable, restart: .failed)),
        ("settings-15-cannot-tell", report(.normal, service: .notRunning, restart: .cannotTell, unproven: [.pictureRecognition])),
        ("settings-17-unproven", report(.normal, service: .idle, unproven: [.pictureRecognition, .soundLabels])),
        ("settings-16-reopen", report(.normal, service: .idle, restart: .stopped(checking: true), unproven: [.pictureRecognition], noSlot: true)),
    ]

    static let popovers: [(String, NeuralEngineStatusReport)] = [
        ("popover-1-stuck", report(.stuck, [.pictureRecognition, .soundLabels])),
        ("popover-2-asked-by-ai", report(.slow, wait: 4 * 60, service: .busy(minutes: 40), asked: true)),
        ("popover-3-unknown", report(.unknown, wait: 14 * 60, service: .idle, asked: true)),
        ("popover-4-waiting-for-password", report(.stuck, restart: .waitingForPassword)),
        ("popover-5-restarted-checking", report(.normal, service: .notRunning, restart: .stopped(checking: true), unproven: [.pictureRecognition])),
        ("popover-6-failed", report(.stuck, restart: .failed)),
        ("popover-7-asked-nothing-to-restart", report(.slow, wait: 4 * 60, service: .notRunning, asked: true)),
        ("popover-8-cannot-tell", report(.normal, service: .notRunning, restart: .cannotTell, unproven: [.pictureRecognition])),
        ("popover-9-reopen", report(.unknown, wait: 14 * 60, service: .notRunning, noSlot: true)),
    ]

    @MainActor private static func render(to out: URL) async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (look, theme, dark) in [("forest", AppTheme.forest, false), ("classic-dark", AppTheme.classic, true)] {
            AppThemeStore.shared.setTheme(theme)
            // Only this process's appearance (as checks/ThemeSwitch does): the user's system setting is not touched.
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for language in [AppLanguage.english, .simplifiedChinese, .spanish] {
                AppLanguageStore.shared.language = language
                func file(_ name: String) -> URL { out.appendingPathComponent("\(name)-\(language.rawValue)-\(look).png") }
                var names: [String] = []
                for (name, report) in settings {
                    try await Snapshot.take(
                        // As the Settings window draws its form: Forest hides the list's own background (SettingsWindowView).
                        Form { NeuralEngineSettingsRows(report: report) }
                            .formStyle(.grouped).scrollDisabled(true)
                            .scrollContentBackground(AppThemePalette.current.isForest ? .hidden : .visible),
                        to: file(name), size: CGSize(width: 586, height: 270), looksKey: true)
                    names.append(name)
                }
                try await Snapshot.take(NeuralEnginePillStrip(), to: file("pill"), looksKey: true)
                names.append("pill")
                for (name, report) in popovers {
                    try await Snapshot.take(
                        NeuralEnginePopoverContent(report: report, onLater: {})
                            .modifier(AppUpdatePopoverChrome()),
                        to: file(name), looksKey: true)
                    names.append(name)
                }
                try PictureSheet.make(names.map(file), to: file("sheet"), title: "Neural Engine: \(language.rawValue), \(look)")
            }
        }
        NSApp.appearance = nil
    }
}

/// The pill in a strip of the toolbar's right group, after the update pill, and alone.
private struct NeuralEnginePillStrip: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 12) {
            toolbar { AppUpdatePillLabel(pill: .ready); NeuralEnginePillLabel() }
            toolbar { NeuralEnginePillLabel() }
        }
        .padding(16)
    }

    private func toolbar(@ViewBuilder pills: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "cpu")
            pills()
            ForEach(["cloud", "square.and.arrow.up", "gearshape", "ellipsis"], id: \.self) { Image(systemName: $0) }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(AppThemePalette.current.window))
    }
}
