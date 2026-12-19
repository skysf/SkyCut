import SwiftUI

// MARK: - The toolbar's Neural Engine pill on real data (Neural Engine plan section 8.3)
//
// What it covers: the pill after the update pill in both toolbars, shown only while SkyCut is stuck or after the AI asked for a
// restart (both permission modes alike), unless the person pressed Later since (NeuralEngineMonitor.showsPill). It never opens
// by itself: a click opens its popover, presented with `.appLanguage()` (a popover doesn't inherit the App's language), whose
// content follows the monitor while open, which reads the service then, as it does for Settings. Subscribes only to
// NeuralEngineMonitor; `.equatable()` at both places, so a toolbar redraw doesn't redraw it.
// What it doesn't: the looks (NeuralEnginePillLabel, NeuralEnginePopoverContent), the restart (NeuralEngineRestartButton).

struct NeuralEnginePill: View, Equatable {
    /// The window's project (nil on the tools' pages); only for equality, like the update pill.
    let project: VideoEditProject?
    @State private var showsPopover = false

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.project === rhs.project }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        if NeuralEngineMonitor.shared.showsPill {
            Button { showsPopover.toggle() } label: { NeuralEnginePillLabel() }
                .buttonStyle(.plain)
                .accessibilityIdentifier("neural-engine-pill")
                .accessibilityLabel(Text("Neural Engine"))
                .instantHelp("What SkyCut can’t do while it waits for the Neural Engine, and what may help")
                .popover(isPresented: $showsPopover, arrowEdge: .top) {
                    NeuralEngineLivePopover { showsPopover = false }.appLanguage()
                }
        }
    }
}

/// The popover's content on the monitor's report, live while it is open.
private struct NeuralEngineLivePopover: View {
    let close: () -> Void

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        NeuralEnginePopoverContent(report: NeuralEngineMonitor.shared.report) {
            NeuralEngineMonitor.shared.later()
            close()
        }
        .modifier(AppUpdatePopoverChrome())
        .onAppear { NeuralEngineMonitor.shared.lineAppeared() }
        .onDisappear { NeuralEngineMonitor.shared.lineDisappeared() }
    }
}
