import SwiftUI

// MARK: - The toolbar's Neural Engine pill and its popover (Neural Engine plan section 8.3)
//
// What it covers: the pill's look (outlined, a warning sign, «Neural Engine», in the theme's colours: it sits after the update
// pill in both toolbars) and what its popover says, under a neutral title: what is unavailable with SkyCut's longest wait and
// when it began, the line of the macOS service every app shares (by the name Settings uses), the AI's request, what a restart may
// do (stop what that service does for macOS or another app, which SkyCut may be waiting behind: a condition, never a promise), and
// Later / Restart…, then «Waiting for the password…» (macOS's dialog has the Cancel), then the outcome (stopped, then checking
// SkyCut's next try). Shown only while stuck or after the AI's request, in both permission modes; it never opens
// by itself. Drawn from one NeuralEngineStatusReport; the buttons only report the click.
// What it doesn't: when it shows and what Later hides (NeuralEngineMonitor), the restart (NeuralEngineRestart, started only by
// NeuralEngineRestartButton), the words (NeuralEngineWords). In both toolbars on real data through NeuralEnginePill (presented
// with `.appLanguage()`); the pictures (scripts/render-neural-engine.sh) pass sample values.

/// The pill itself, like the update pill's outlined look.
struct NeuralEnginePillLabel: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let palette = AppThemePalette.current
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .bold))
            Text("Neural Engine")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(palette.accent)
        .padding(.leading, 8)
        .padding(.trailing, 11)
        .frame(height: 26)
        .background {
            // An opaque base first (the toolbar's divider may run behind it, as AIActivityBadgeBackground notes).
            Capsule().fill(palette.window)
            Capsule().strokeBorder(palette.accent, lineWidth: 1)
        }
        .contentShape(Capsule())
    }
}

/// What the pill's popover says.
struct NeuralEnginePopoverContent: View {
    let report: NeuralEngineStatusReport
    let onLater: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 0) {
            AppUpdateHeader(icon: "exclamationmark.triangle", title: L10n("Neural Engine"),
                            subtitle: NeuralEngineWords.skyCut(report, locale: locale))
            VStack(alignment: .leading, spacing: 6) {
                if let since = NeuralEngineWords.since(report, locale: locale) { line(since) }
                line(NeuralEngineWords.namedService(report.service, locale: locale))
                if let hint = NeuralEngineWords.hint(report) { line(hint) }
                if report.requestedByAI { line(L10n("The AI asked you to stop it.")) }
                if let reopen = NeuralEngineWords.reopen(report) { line(reopen) }
            }
            .padding(.top, 12)
            if report.canRestart {
                AppUpdateNoteBox(text: L10n("With an administrator’s permission, SkyCut can stop what this service is preparing for macOS or another app; if SkyCut was waiting behind it, SkyCut can then try again."),
                                 tone: .amber)
                    .padding(.top, 12)
            }
            // The restart's line stands above the buttons (some outcomes are long in Spanish); while macOS asks for the password
            // there are none.
            if let restart = NeuralEngineWords.restart(report.restart) {
                HStack(spacing: 8) {
                    if report.restart == .waitingForPassword { ProgressView().controlSize(.small) }
                    Text(verbatim: restart).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 12)
            }
            if report.restart != .waitingForPassword {
                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    buttons
                }
                .padding(.top, 12)
            }
            if report.canRestart {
                Text("Restart… asks for an administrator’s permission to stop this service, which may be working for macOS or another app; macOS starts it again when it needs it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("Later", action: onLater)
            .instantHelp("Hide this until SkyCut waits again or the AI asks")
        if report.canRestart {
            NeuralEngineRestartButton(prominent: true)
        }
    }

    private func line(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
