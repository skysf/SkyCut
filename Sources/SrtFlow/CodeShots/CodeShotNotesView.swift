import SwiftUI

// MARK: - A code shot's lines in the web-motion inspector (code-shots plan section 11)
//
// What it covers: under a code shot's form, its moments, read-only, each its name and second in the page (a moment its piece
// doesn't show says it is trimmed out), a simpler drawing method used on this Mac, and the spans an earlier version still
// draws with what Re-render does. Plain controls in the inspector's narrow column (docs/architecture/inspector-layout.md): a
// name too long for the row is shortened in the middle, never widening the column.
// What it doesn't: the values and the words (CodeShotNotes, MotionMethodNote), the form (WebMotionInspectorSection).

struct CodeShotNotesView: View {
    let notes: CodeShotNotes
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 6) {
            if !notes.moments.isEmpty {
                Text("Key moments").font(.caption.weight(.medium))
                Text("Set by the page. With Linkage on, what the AI tied to a moment moves with it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(notes.moments.enumerated()), id: \.offset) { _, moment in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: moment.name)
                            .font(.caption.monospaced())
                            .foregroundStyle(moment.shown ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(verbatim: CodeShotNotes.time(of: moment, locale: locale))
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
            if let method = notes.method {
                Text(verbatim: method.line).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !notes.earlier.isEmpty {
                Text(verbatim: notes.earlierLine(locale: locale)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
