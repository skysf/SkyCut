import SwiftUI

// MARK: - Settings › General › Neural Engine (Neural Engine plan section 8.3)
//
// What it covers: the section under Software Update: two lines apart, each with its name (NeuralEngineWords): SkyCut's recognition
// and voices (working normally, or what is slow or unavailable and for how long), and the macOS service every app shares (its
// compile service: checking, not running, idle, busy for how long); the hint when the wait can't be pinned on the service; the
// AI's request; Restart… while the service runs, then «Waiting for the password…» (macOS's dialog has the Cancel), then the
// outcome; and the small print. Drawn from one NeuralEngineStatusReport; Restart… is NeuralEngineRestartButton (the only place a
// restart starts).
// What it doesn't: the values (NeuralEngineMonitor), the restart (NeuralEngineRestart), the words (NeuralEngineWords). In
// Settings on real data through NeuralEngineSettingsSection; the pictures (scripts/render-neural-engine.sh) pass sample values.

struct NeuralEngineSettingsRows: View {
    let report: NeuralEngineStatusReport
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Section("Neural Engine") {
            LabeledContent {
                Text(verbatim: NeuralEngineWords.skyCut(report, locale: locale))
                    .foregroundStyle(report.state == .normal ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Text(verbatim: NeuralEngineWords.skyCutName)
            }
            LabeledContent {
                Text(verbatim: NeuralEngineWords.service(report.service, locale: locale))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Text(verbatim: NeuralEngineWords.serviceName)
            }
            if let hint = NeuralEngineWords.hint(report) {
                caption(hint)
            }
            if report.requestedByAI {
                caption(L10n("The AI asked you to stop it."))
            }
            if let reopen = NeuralEngineWords.reopen(report) {
                caption(reopen)
            }
            if report.canRestart || report.restart != .none {
                restartRow
                caption(L10n("Restart… asks for an administrator’s permission to stop this service, which may be working for macOS or another app; macOS starts it again when it needs it."))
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
            if report.canRestart, report.restart != .waitingForPassword {
                NeuralEngineRestartButton()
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
