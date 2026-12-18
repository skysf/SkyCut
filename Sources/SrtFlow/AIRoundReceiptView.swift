import SwiftUI
import SrtFlowShared

// MARK: - The receipt in the AI banner's popover (edit receipt plan section 9)
//
// What it covers: below "made N edits", this round's receipt as the person sees it: one row of counts (changed, fixed, needs
// a look, unverified: EditReceiptCounts and AIRound.fixedCount), a few spots, problems first (ReceiptRows: each the change's own
// time and the reason that matters most; a click lands a second before it, paused: SpotPlayer.jump), "and N more", "Fix these"
// while ready fixes remain, and "Watch only these spots" (it closes the popover so the preview can be seen, then
// SpotPlayer.watch). After "Fix these": how many were fixed and which were held and why, each at its own time; a refusal gets
// its short line. While the receipt is being made it says so quietly and the
// last receipt stays. Everything shown is in the app's language (ReceiptWords), never the receipt's English. Nothing here opens
// by itself: the popover is opened by the person, and the read starts then (RoundReceiptStore.open).
// What it doesn't: reading or applying (RoundReceiptStore, EditFixApply), the rest of the popover (AIActivityDetails).

struct AIRoundReceiptView: View {
    @ObservedObject var store: RoundReceiptStore
    @ObservedObject var round: AIRound
    let project: VideoEditProject
    /// Closes the popover (the preview must be seen while the spots play).
    let close: () -> Void

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 10) {
            if let shown = store.shown, let receipt = shown.receipt {
                if receipt.isEmpty && receipt.couldNotCheck.isEmpty {
                    receiptNote("The project is as it was before this round.")
                } else {
                    counts(receipt.counts)
                    spots(receipt)
                }
                if shown.reading {
                    receiptWaiting("Checking again…")
                } else if shown.failed {
                    receiptNote("SkyCut couldn’t check this round’s changes.")   // the last receipt stays above
                }
                outcome(shown.fixed)
                buttons(shown, receipt)
            } else if store.shown?.failed == true {
                receiptNote("SkyCut couldn’t check this round’s changes.")
            } else {
                receiptWaiting("Checking this round’s changes…")
            }
        }
        .accessibilityIdentifier("ai-round-receipt")
        .onAppear { store.open(project) }
        .onDisappear { store.close() }
    }

    // MARK: Counts and spots

    private func counts(_ counts: ReceiptCounts) -> some View {
        HStack(alignment: .top, spacing: 4) {
            receiptCount(counts.changed, label: "Changed")
            receiptCount(round.fixedCount, label: "Fixed")
            receiptCount(counts.needsLook, label: "Needs a look")
            receiptCount(counts.unverified, label: "Unverified")
        }
        .accessibilityElement(children: .combine)
    }

    private func receiptCount(_ value: Int, label: LocalizedStringKey) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: "\(value)")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(value == 0 ? .secondary : .primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func spots(_ receipt: EditReceipt) -> some View {
        let listed = ReceiptRows.spots(receipt)
        ForEach(Array(listed.rows.enumerated()), id: \.offset) { _, line in row(line) }
        if listed.more > 0 {
            Text(verbatim: String(format: L10n("and %d more"), listed.more))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The change's own time and why; a click lands a second before it, paused.
    private func row(_ line: ReceiptRow) -> some View {
        Button { SpotPlayer.jump(to: line.landing, in: project) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: TransportReadout.label(line.time))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(verbatim: line.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .instantHelp(verbatim: line.help)
    }

    // MARK: Fix these, Watch only these spots

    @ViewBuilder private func outcome(_ fixed: EditFixApply.BannerOutcome?) -> some View {
        switch fixed {
        case .applied(let done, let held)?:
            receiptNote(verbatim: String(format: L10n("Fixed %d."), done.count))
            heldRows(held, header: true)
        case .refused(let why, _, let held)?:
            receiptNote(verbatim: ReceiptWords.refusal(why))
            heldRows(held, header: false)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func heldRows(_ held: [HeldFix], header: Bool) -> some View {
        if !held.isEmpty {
            if header { receiptNote("Not fixed:") }
            ForEach(Array(ReceiptRows.held(held).enumerated()), id: \.offset) { _, line in row(line) }
        }
    }

    @ViewBuilder private func buttons(_ shown: RoundReceiptStore.Shown, _ receipt: EditReceipt) -> some View {
        let fixable = receipt.fixes?.ready.isEmpty == false && round.phase == .finished && !shown.fixing && !shown.reading
        let watchable = !receipt.watchedSpots.isEmpty
        if fixable || watchable {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { fixButton(fixable); watchButton(receipt, watchable) }
                VStack(alignment: .leading, spacing: 8) { fixButton(fixable); watchButton(receipt, watchable) }
            }
        }
    }

    @ViewBuilder private func fixButton(_ shown: Bool) -> some View {
        if shown {
            Button("Fix these") { store.fix(project) }
                .instantHelp("Apply the fixes that keep every word heard, as one step you can undo")
        }
    }

    @ViewBuilder private func watchButton(_ receipt: EditReceipt, _ shown: Bool) -> some View {
        if shown {
            Button("Watch only these spots") {
                close()
                SpotPlayer.watch(receipt.watchedSpots.map { $0.from...$0.to }, in: project)
            }
            .instantHelp("Play each spot from a second before to a second after; pause or click the timeline to stop")
        }
    }

    // MARK: Quiet lines

    private func receiptNote(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func receiptNote(verbatim text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func receiptWaiting(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            receiptNote(text)
        }
    }
}
