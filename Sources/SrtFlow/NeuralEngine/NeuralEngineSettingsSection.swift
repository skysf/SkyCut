import SwiftUI

// MARK: - Settings › General › Neural Engine on real data (Neural Engine plan section 8.3)
//
// What it covers: the rows (NeuralEngineSettingsRows) on the monitor's report, under Software Update; while the section is on
// screen the monitor reads the compile service every minute (plan 6.1: readings run only then, or while SkyCut waits).
// Subscribes only to NeuralEngineMonitor.
// What it doesn't: the rows' looks and words, the restart (NeuralEngineRestartButton).

struct NeuralEngineSettingsSection: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        NeuralEngineSettingsRows(report: NeuralEngineMonitor.shared.report)
            .onAppear { NeuralEngineMonitor.shared.settingsAppeared() }
            .onDisappear { NeuralEngineMonitor.shared.settingsDisappeared() }
    }
}
