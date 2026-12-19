import SwiftUI

// MARK: - The toolbar's Neural Engine pill and its popover (Neural Engine plan section 8.3)
//
// What it covers: the pill's look (outlined, a warning sign, «Neural Engine», in the theme's colours: it sits after the update
// pill in both toolbars) and what its popover says, under a neutral title: what is unavailable with SkyCut's longest wait and
// when it began, macOS's line, the AI's request, what a restart may do (stop macOS's work SkyCut may be waiting behind: a
// condition, never a promise), and Later / Restart…, then «Waiting for the password…» and Cancel, then the outcome (stopped,
// then checking SkyCut's next try). Shown only while stuck or after the AI's request, in both permission modes; it never opens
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
                line(macOSLine)
                if let hint = NeuralEngineWords.hint(report) { line(hint) }
                if report.requestedByAI { line(L10n("The AI asked you to stop it.")) }
                if let reopen = NeuralEngineWords.reopen(report) { line(reopen) }
            }
            .padding(.top, 12)
            if report.canRestart {
                AppUpdateNoteBox(text: L10n("With an administrator’s permission, SkyCut can stop what macOS is preparing for the Neural Engine; if SkyCut was waiting behind it, SkyCut can then try again."),
                                 tone: .amber)
                    .padding(.top, 12)
            }
            // An outcome gets a line of its own above the buttons (some are long in Spanish); the wait keeps its spinner beside
            // Cancel.
            if report.restart != .waitingForPassword, let outcome = NeuralEngineWords.restart(report.restart) {
                Text(verbatim: outcome).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            HStack(spacing: 8) {
                if report.restart == .waitingForPassword {
                    ProgressView().controlSize(.small)
                    Text(verbatim: NeuralEngineWords.restart(report.restart) ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                buttons
            }
            .padding(.top, 12)
            if report.canRestart {
                Text("Restart… asks for an administrator’s permission to stop macOS’s work for the Neural Engine; macOS starts it again when it needs it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if report.restart == .waitingForPassword {
            NeuralEngineCancelButton()
        } else {
            Button("Later", action: onLater)
                .instantHelp("Hide this until SkyCut waits again or the AI asks")
            if report.canRestart {
                NeuralEngineRestartButton(prominent: true)
            }
        }
    }

    private var macOSLine: String {
        String(format: L10n("macOS: %@"), NeuralEngineWords.service(report.service, locale: locale))
    }

    private func line(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
