import SwiftUI

// MARK: - The bar over the preview while cleaned-up motions have no picture
//
// Owns: what it says in each state (cleaned up, some still missing, rendering, something failed) and its one button. Nothing renders without it:
// a project whose motion files were cleaned up stays as it is until somebody clicks (docs/plans/2026-12-13-motion-files.md, the user's
// decisions). Approved as a mockup 2026-12-13. One line where it fits, else the button goes under the text: the text is never cut short.
// Does not own: the state (WebMotionFilesStatus), rendering (WebMotionRecovery). Shown by the editor's preview pane under the missing-media bar.

struct WebMotionFilesBar: View {
    let project: VideoEditProject
    let status: WebMotionFilesStatus
    @ObservedObject private var languageStore = AppLanguageStore.shared

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                message.lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                button
            }
            VStack(alignment: .leading, spacing: 6) {
                message.fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    button
                }
            }
            // Measured without a width (a window asking for its smallest size) the text would stand one letter per line.
            .frame(minWidth: 320, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(status.failure != nil && status.run == nil ? AnyShapeStyle(.orange.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.5)))
    }

    private var message: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let run = status.run {
                ProgressView(value: Double(run.done), total: Double(max(1, run.total)))
                    .progressViewStyle(.linear)
                    .frame(width: 90)
                Text(verbatim: String(format: L10n("Rendering the motions again: %lld of %lld"), Int64(min(run.done + 1, run.total)), Int64(run.total)))
                Text(verbatim: String(format: L10n("%@ left"), WebMotionEstimate.about(run.secondsLeft))).foregroundStyle(.secondary)
            } else if let failure = status.failure {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(verbatim: String(format: L10n("Motions that couldn’t be rendered: %lld. %@"), Int64(failure.movies), failure.reason))
            } else if let cleaned = status.cleaned {
                Image(systemName: "film").foregroundStyle(.secondary)
                Text(verbatim: cleaned.isEveryMotion ? L10n("The motion files were cleaned up. Render them again to see the picture.")
                    : String(format: L10n("Motions still to render: %lld. Those clips have no picture yet."), Int64(cleaned.movies)))
            }
        }
        .font(.caption)
    }

    private var button: some View {
        Button(title) {
            let rendering = status.run != nil
            Task {
                if rendering { await WebMotionRecovery.stop(project) } else { await WebMotionRecovery.renderAgain(project) }
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var title: String {
        if status.run != nil { return L10n("Stop") }
        if status.failure != nil { return L10n("Try Again") }
        guard let cleaned = status.cleaned else { return "" }
        return String(format: cleaned.isEveryMotion ? L10n("Render Again (%@, %@)") : L10n("Continue Rendering (%@, %@)"),
                      WebMotionEstimate.about(cleaned.seconds), WebMotionEstimate.size(cleaned.bytes))
    }
}
