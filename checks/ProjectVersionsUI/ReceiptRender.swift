import AppKit
import SwiftUI
import SrtFlowCore
@testable import SrtFlowShared
@testable import SrtFlow

// The AI banner popover's receipt (edit receipt PR 2 part B) in six states, for the user's OK before the review
// (scripts/render-project-versions.sh): a finished round with fixes ready; after "Fix these" (fixed, and one held with why);
// unverified spots and "and N more"; the receipt still being made; a round that left the project as it was; a round changed by
// hand after the AI's last change (B139: the reason replaces Undo This Round). Each on its own headless project whose round of
// AI changes just ended; the receipt is staged in the popover's store (no read runs), its numbers made to agree with its
// rows. Then one contact sheet of the six per language and theme. Only images, no verdicts.

@MainActor
enum ReceiptRender {
    /// The six states, in the order the sheet shows them.
    static let names = ["4-receipt-fixes-ready", "5-receipt-after-fix", "6-receipt-unverified", "7-receipt-checking",
                        "8-receipt-no-changes", "9-receipt-changed-by-hand"]

    struct Scene {
        let name: String
        let project: VideoEditProject
        let stage: () -> Void
    }

    /// The state's own project (a title on a placeholder clip), its round finished.
    static func scene(_ name: String, work: URL, state: TimelineState) throws -> Scene {
        guard let project = OpenProjects.shared.newProject(savingAs: work.appendingPathComponent("\(name).skycut"), placement: .background)
        else { throw AIToolError("could not create \(name): \(OpenProjects.shared.failure ?? "unknown")") }
        project.restoreTimeline(state)
        project.effectiveUndoManager?.removeAllActions()
        _ = project.saveNow()
        let round = finishedRound(project, changes: name.hasSuffix("no-changes") ? 3 : 23, byHand: name.hasSuffix("by-hand"))
        if name.hasSuffix("after-fix") { round.noteFixed(2) }
        let key = RoundReceiptStore.Round(id: round.id, generation: project.documentGeneration)
        let staged = shown(name, key: key, after: project.state)
        return Scene(name: name, project: project, stage: { RoundReceiptStore.of(project).show(staged) })
    }

    /// The AI's changes, in its call context (they are the round's own), then the round's end; `byHand` adds the person's edit.
    private static func finishedRound(_ project: VideoEditProject, changes: Int, byHand: Bool) -> AIRound {
        let round = AISession.shared.round(for: project)
        round.noteCall(client: "claude-code")
        round.beginIfNeeded(project: project)
        let context = AICallContext(client: "Claude Code", project: project.shortID, stopsWith: project.shortID).within(round)
        for index in 0..<changes {
            AICallContext.$current.withValue(context) {
                _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.textOverlays[0].text = "Take \(index)" } }
            }
            round.noteChange()
        }
        if byHand {
            _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.textOverlays[0].text = "By hand" } }
        }
        round.finishRound()
        return round
    }

    // MARK: The staged receipts

    private static func shown(_ name: String, key: RoundReceiptStore.Round, after: TimelineState) -> RoundReceiptStore.Shown {
        let across = ClippedWord(state: .clipped, word: "across", clip: "a", at: 4.4, verdict: .onSpeech)
        let drift = SyncFinding(status: .drift, picture: "p", sound: "s", at: SourceSpan(start: 13.5, end: 20), offsetBefore: 0,
                                offsetAfter: 0.12, speedChanged: false, why: "")
        let fixes = [ReceiptFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 4.4, clip: "a", field: .sourceOut, from: 4.4,
                                to: 4.62, word: "across", why: ""),
                     ReceiptFix(id: "f2", kind: .resync, track: "A2", at: 13.5, clip: "s", field: .start, from: 13.62, to: 13.5,
                                word: nil, why: "")]
        let held = HeldFix(id: "f3", kind: .cutIntoPause, track: "V1", at: 45.2, clip: "b", reason: .handsOff)
        switch name {
        case "4-receipt-fixes-ready":
            let ready = receipt(changes: 6, clipped: [across], sync: [drift], spots: [
                [(.clippedWord("across", maybe: false), 4.4), (.cut(track: "V1", verdicts: [.inPause, .onSpeech]), 4.4)],
                [(.edited(track: "A2", sound: true), 13), (.sync(.drift), 13.5)],
                [(.edited(track: "V1", sound: false), 32)]
            ], ready: fixes)
            return .init(round: key, receipt: ready, after: after)
        case "5-receipt-after-fix":
            let again = receipt(changes: 6, clipped: [ClippedWord(state: .clipped, word: "really", clip: "b", at: 45.2, verdict: .onSpeech)],
                                spots: [[(.edited(track: "V1", sound: false), 3.9)], [(.edited(track: "A2", sound: true), 13)],
                                        [(.edited(track: "V1", sound: false), 32)],
                                        [(.cut(track: "V1", verdicts: [.onSpeech]), 45.2), (.clippedWord("really", maybe: false), 45.2)]])
            return .init(round: key, receipt: again, after: after, fixed: .applied(fixed: fixes, held: [held]))
        case "6-receipt-unverified":
            let maybe = ClippedWord(state: .maybeClipped, word: "three", clip: "c", at: 15.1, verdict: .unverified)
            var spots: [[(SpotReason, Double)]] = [
                [(.cut(track: "V1", verdicts: [.unverified]), 3)], [(.sync(.unverified), 10.5)],
                [(.clippedWord("three", maybe: true), 15.1), (.cut(track: "V1", verdicts: [.inPause, .unverified]), 15.1)],
                [(.moved(track: "A2", sound: true, shift: 0.4), 22)]
            ]
            spots += (0..<8).map { [(SpotReason.edited(track: "V1", sound: false), 31 + 6 * Double($0))] }
            return .init(round: key, receipt: receipt(changes: 14, clipped: [maybe], unverified: 2, spots: spots, more: 3), after: after)
        case "7-receipt-checking":
            return .init(round: key, reading: true)
        case "8-receipt-no-changes":
            return .init(round: key, receipt: receipt(changes: 0, spots: []), after: after)
        default:
            let handled = receipt(changes: 4, clipped: [across], spots: [
                [(.clippedWord("across", maybe: false), 4.4)], [(.edited(track: "V1", sound: false), 10)]
            ], ready: [fixes[0]])
            return .init(round: key, receipt: handled, after: after)
        }
    }

    /// A receipt whose counts agree with its rows: `changes` run changes, the words split, the pairs out of step, `unverified`
    /// parts SkyCut could not check, the spots (each its reasons at their own times, padded by a second) and how many more
    /// there are, the ready fixes.
    private static func receipt(changes: Int, clipped: [ClippedWord] = [], sync: [SyncFinding] = [], unverified: Int = 0,
                                spots: [[(SpotReason, Double)]], more: Int = 0, ready: [ReceiptFix] = []) -> EditReceipt {
        let change = RunChangeEntry(kind: .changed, track: "V1", clip: "a", file: "/media/take.mov", before: nil, after: nil,
                                    sourceBefore: nil, sourceAfter: nil, neighbour: nil)
        var made = EditReceipt(
            summary: "", wordsRevision: "render", output: [],
            words: EditReceipt.Words(lost: [], added: [], clipped: clipped, unknown: []), cuts: [], sync: sync, replacedSound: [],
            subtitles: [], frameRate: [], changes: Array(repeating: change, count: changes), moves: [], gaps: [], items: [],
            unchanged: EditReceipt.Unchanged(runs: 12, moved: 3, tracks: []),
            spots: spots.map { marks in
                Spot(from: max(0, marks.map(\.1).min()! - 1), to: marks.map(\.1).max()! + 1, reasons: marks.map(\.0.text),
                     marks: marks.map { SpotMark(reason: $0.0, at: $0.1) })
            }, moreSpots: more,
            couldNotCheck: (0..<unverified).map { "part \($0)" }
        )
        made.setFixes(ReceiptFixes(revision: "render", ready: ready, held: []))
        return made
    }

    // MARK: Contact sheets

    /// The pictures side by side, three to a row, each with its name above it.
    static func contactSheet(_ files: [URL], to file: URL, title: String) throws {
        let images = files.compactMap { NSImage(contentsOf: $0).flatMap { $0.representations.first as? NSBitmapImageRep } }
        guard images.count == files.count, !images.isEmpty else { throw AIToolError("could not read the pictures for \(title)") }
        let columns = 3, gap = 40, caption = 44
        let cell = (width: images.map(\.pixelsWide).max()!, height: images.map(\.pixelsHigh).max()! + caption)
        let rows = (images.count + columns - 1) / columns
        let size = NSSize(width: columns * cell.width + (columns + 1) * gap, height: rows * cell.height + (rows + 1) * gap + caption)
        guard let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw AIToolError("could not make \(file.lastPathComponent)")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        NSColor(white: 0.5, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.white]
        (title as NSString).draw(at: NSPoint(x: gap, y: Int(size.height) - gap - 26), withAttributes: label)
        for (index, image) in images.enumerated() {
            let column = index % columns, row = index / columns
            let x = gap + column * (cell.width + gap)
            let top = Int(size.height) - gap - caption - row * (cell.height + gap)
            (files[index].deletingPathExtension().lastPathComponent as NSString)
                .draw(at: NSPoint(x: x, y: top - 30), withAttributes: label)
            image.draw(in: NSRect(x: x, y: top - caption - image.pixelsHigh, width: image.pixelsWide, height: image.pixelsHigh))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = sheet.representation(using: .png, properties: [:]) else { throw AIToolError("could not encode \(file.lastPathComponent)") }
        try png.write(to: file)
        print("rendered \(file.lastPathComponent) \(Int(size.width))x\(Int(size.height))")
    }
}
