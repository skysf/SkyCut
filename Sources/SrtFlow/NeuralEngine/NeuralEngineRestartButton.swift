import SwiftUI

// MARK: - The two places a restart can start: Restart… in Settings › General and in the pill's popover (plan 8.1)
//
// What it covers: the Restart… and Cancel buttons both places show, and the click value a restart needs: only this file can
// make one, and there is no other way to start one, so no tool, AI call or other code can (checks/neural-engine-wiring.sh).
// Restart… asks NeuralEngineRestart to start (it does nothing while one runs); Cancel ends the wait for the password. In debug
// builds the checks can click on a restart of their own, whose runner is a recorder; never on the App's.
// What it doesn't: the restart itself (NeuralEngineRestart), the rest of the row and the popover.

/// A click on Restart…: made only by NeuralEngineRestartButton.
struct NeuralEngineClick {
    fileprivate init() {}
}

struct NeuralEngineRestartButton: View {
    /// The popover's prominent look; Settings uses the plain one.
    var prominent = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        if prominent {
            button.buttonStyle(.borderedProminent).tint(AppThemePalette.current.accent)
        } else {
            button
        }
    }

    private var button: some View {
        Button("Restart…") { NeuralEngineRestart.shared.start(NeuralEngineClick()) }
            .instantHelp("Restart… asks for an administrator’s permission to stop macOS’s work for the Neural Engine; macOS starts it again when it needs it.")
    }
}

struct NeuralEngineCancelButton: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Button("Cancel") { NeuralEngineRestart.shared.cancel() }
            .instantHelp("Stop waiting for the password")
    }
}

#if DEBUG
extension NeuralEngineRestartButton {
    /// The checks' click, on a restart of their own (only `shared` has the real runner).
    @MainActor static func clickForChecks(_ restart: NeuralEngineRestart) {
        precondition(restart !== NeuralEngineRestart.shared, "the checks never click the App's own button")
        restart.start(NeuralEngineClick())
    }
}
#endif
