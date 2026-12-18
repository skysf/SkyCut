import SwiftUI

// MARK: - Settings › General › Neural Engine (Neural Engine plan section 8.3)
//
// What it covers: the section under Software Update: two lines apart, SkyCut's (working normally, or what is slow or
// unavailable and for how long) and macOS's (its compile service: checking, not running, idle, busy for how long); the hint
// when the wait can't be pinned on the service; the AI's request; Restart… while the service runs, then «Waiting for the
// password…» and Cancel, then the outcome; and the small print. Drawn from one NeuralEngineStatusReport; the two buttons only
// report the click.
// What it doesn't: the values (the monitor: plan N2), the restart (N4: only these buttons and the popover's start it), the
// words (NeuralEngineWords). Until N4 places it in Settings on real data, only the pictures draw it
// (scripts/render-neural-engine.sh).

struct NeuralEngineSettingsRows: View {
    let report: NeuralEngineStatusReport
    let onRestart: () -> Void
    let onCancel: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Section("Neural Engine") {
            LabeledContent {
                Text(verbatim: NeuralEngineWords.skyCut(report, locale: locale))
                    .foregroundStyle(report.state == .normal ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Text(verbatim: "SkyCut")
            }
            LabeledContent {
                Text(verbatim: NeuralEngineWords.service(report.service, locale: locale))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Text(verbatim: "macOS")
            }
            if let hint = NeuralEngineWords.hint(report) {
                caption(hint)
            }
            if report.requestedByAI {
                caption(L10n("The AI asked you to restart it."))
            }
            if report.service.isRunning || report.restart != .none {
                restartRow
                caption(L10n("Restarting asks for an administrator’s password; macOS may start its own work again."))
            }
        }
    }

    private var restartRow: some View {
        HStack(alignment: .center, spacing: 8) {
            if report.restart == .waitingForPassword {
                ProgressView().controlSize(.small)
            }
            if let line = NeuralEngineWords.restart(report.restart) {
                Text(verbatim: line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if report.restart == .waitingForPassword {
                Button("Cancel", action: onCancel)
            } else if report.service.isRunning {
                Button("Restart…", action: onRestart)
                    .instantHelp("Restart the Neural Engine; macOS asks for an administrator’s password first")
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
