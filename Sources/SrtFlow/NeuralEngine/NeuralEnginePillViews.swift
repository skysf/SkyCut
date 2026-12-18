import SwiftUI

// MARK: - The toolbar's Neural Engine pill and its popover (Neural Engine plan section 8.3)
//
// What it covers: the pill's look (outlined, a warning sign, «Neural Engine», in the theme's colours: it sits after the update
// pill in both toolbars) and what its popover says: what is unavailable and since when, macOS's line, what a restart does, and
// Later / Restart…, then «Waiting for the password…» and Cancel, then the outcome. Shown only while stuck or after the AI's
// request, in both permission modes; it never opens by itself. Drawn from one NeuralEngineStatusReport; the buttons only report
// the click.
// What it doesn't: when it shows and what Later hides (the monitor: plan N2), the restart (N4), the words (NeuralEngineWords).
// Until N4 puts the pill in the toolbars on real data, only the pictures draw these (scripts/render-neural-engine.sh).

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
    let onRestart: () -> Void
    let onCancel: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 0) {
            AppUpdateHeader(icon: "exclamationmark.triangle", title: title,
                            subtitle: NeuralEngineWords.since(report, locale: locale) ?? NeuralEngineWords.skyCut(report, locale: locale))
            VStack(alignment: .leading, spacing: 6) {
                line(macOSLine)
                if let hint = NeuralEngineWords.hint(report) { line(hint) }
            }
            .padding(.top, 12)
            AppUpdateNoteBox(text: L10n("Restarting ends the Neural Engine’s current work, so SkyCut can use it again."), tone: .amber)
                .padding(.top, 12)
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
            if report.service.isRunning {
                Text("Restarting asks for an administrator’s password; macOS may start its own work again.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if report.restart == .waitingForPassword {
            Button("Cancel", action: onCancel)
        } else {
            Button("Later", action: onLater)
            if report.service.isRunning {
                Button("Restart…", action: onRestart)
                    .buttonStyle(.borderedProminent)
                    .tint(AppThemePalette.current.accent)
            }
        }
    }

    private var title: String {
        report.requestedByAI && report.state != .stuck
            ? L10n("The AI asks you to restart the Neural Engine") : L10n("The Neural Engine is busy")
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
