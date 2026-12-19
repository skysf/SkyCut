import AppKit
import CryptoKit
import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// The edit receipt's App side on real App objects (scripts/check-edit-receipt.sh; docs/architecture/edit-receipt.md):
// - FieldChecks.swift: every stored field compared or left out with a reason; the fields once unseen now show.
// - AdapterChecks.swift: snapshots of real timelines and the whole analysis (hashes, word index, the cut judge, levels).
// - IdentityChecks.swift: each side's files as they were frozen (a file replaced in place, renamed, read stale).
// - TranscriptionChecks.swift: trusted recognition and the harvester's windows into the index, bound to the file read.
// - WordStoreChecks.swift: content hashes, the word file's merge, the store's writes, the Save As carry.
// - ToolChecks.swift: the rolling baseline and get_timeline changes=true / since through the real router.
// - RetryChecks.swift: a read whose words can be had later keeps its baseline; a since read writes nothing.
// - HandsOffChecks.swift: the person's hand edits recorded as hands-off ranges (not the AI's, not undo / redo / restores), saved.
// - FixChecks.swift: the receipt's fixes through the real router (full access, request approval, stale, by hand, the banner).
// - FixBackChecks.swift: every fix kind applied, then read: nothing offered back, the spot reads as fixed.
// - PopoverChecks.swift: the AI banner popover's own read, two readers' fixes, when the popover reads, Fix these.
// - PopoverReadChecks.swift: the popover's read while it transcribes (a stand-in recognizer): what lands and when it reads.
// - RoundTimeChecks.swift: SkyCut's own time per round through the router (overlaps once, waits apart, jobs, get_status).
// - ShotChecks.swift: code shots and ties in the snapshot, moments followed or left off (and why), drawn again, a part render's kept
//   frames by both movies' receipts, follow near 0:00 and merged tied lines reported, no moments section without code shots.
// - ShotTieChecks.swift: ties made alone, the page's hit, splits and their undo, a tied picture on V1, what moves with a tied item.
// - ShotCostChecks.swift: what code shots cost a round, as counted work: pages named, looks through the clips, a clip's size.
// Never touches the user's SkyCut, keychain or Application Support (an isolated bundle id and temporary folders).

@MainActor
final class Checks {
    private(set) var count = 0
    private(set) var failures = 0

    func require(_ condition: Bool, _ message: String) {
        count += 1
        if !condition {
            failures += 1
            print("FAIL: \(message)")
        }
    }
}

@main enum EditReceiptChecks {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        let domain = isolatedRunDomain("com.srtflow.SrtFlow.editreceiptcheck")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        setbuf(stdout, nil)
        _ = NSApplication.shared
        guard let workPath = ProcessInfo.processInfo.environment["SRTFLOW_EDIT_RECEIPT_CHECK_DIR"] else {
            fatalError("SRTFLOW_EDIT_RECEIPT_CHECK_DIR is required")
        }
        let checks = Checks()
        do {
            let media = try await Media(work: URL(fileURLWithPath: workPath, isDirectory: true).resolvingSymlinksInPath())
            try runFieldChecks(checks, media: media)
            try await runWordStoreChecks(checks, media: media)
            try await runAdapterChecks(checks, media: media)
            try await runIdentityChecks(checks, media: media)
            try await runTranscriptionChecks(checks, media: media)
            try await runToolChecks(checks, media: media)
            try await runRetryChecks(checks, media: media)
            try await runHandsOffChecks(checks, media: media)
            try await runFixChecks(checks, media: media)
            try await runFixBackChecks(checks, media: media)
            try await runPopoverChecks(checks, media: media)
            try await runPopoverReadChecks(checks, media: media)
            try await runRoundTimeChecks(checks, media: media)
            try await runShotChecks(checks, media: media)
            try runShotTieChecks(checks, media: media)
            try await runShotCostChecks(checks, media: media)
        } catch {
            checks.require(false, "unexpected error: \(error)")
        }
        print("\(checks.count - checks.failures)/\(checks.count) passed")
        exit(checks.failures == 0 ? 0 : 1)
    }
}

/// The script's media, probed, and the take's words as the receipt expects them.
struct Media {
    let work: URL
    let talk: URL
    let music: URL
    let talkInfo: MediaInfo

    init(work: URL) async throws {
        self.work = work
        talk = work.appendingPathComponent("talk.mov")
        music = work.appendingPathComponent("music.wav")
        talkInfo = try await MediaProbe.probe(url: talk, ffmpeg: nil).get()
    }

    /// Sentence s (0…2), word k (0…3) of the take: "s<s>w<k>", 0.3 s long.
    static let words: [TimedWord] = {
        var words: [TimedWord] = []
        let starts: [Double] = [0.5, 3.3, 6.1]
        for sentence in 0..<3 {
            for word in 0..<4 {
                let start: Double = starts[sentence] + 0.5 * Double(word)
                words.append(TimedWord(text: "s\(sentence)w\(word)", start: start, end: start + 0.3))
            }
        }
        return words
    }()

    /// The take's whole-file SHA-256, computed here the way any other program would.
    var talkHash: String {
        get throws { SHA256.hash(data: try Data(contentsOf: talk)).map { String(format: "%02x", $0) }.joined() }
    }

    /// The take on V1 with its own sound, `[from, to)` of it at timeline 0.
    func talkClip(from: Double = 0, to: Double = 9, at start: Double = 0) -> EditClip {
        EditClip(sourceURL: talk, sourceStart: from, sourceDuration: to - from, timelineStart: start, info: talkInfo)
    }

    /// A folder with a word index holding the take's words (covered 0…9 s), as a project there would have it.
    func seededFolder(_ name: String) throws -> URL {
        let folder = work.appendingPathComponent(name, isDirectory: true)
        let words = folder.appendingPathComponent("SkyCut/Words", isDirectory: true)
        try FileManager.default.createDirectory(at: words, withIntermediateDirectories: true)
        let entry = ProjectWordFile.Entry(locale: "en-US", recognizer: "seeded", configVersion: 1,
                                          covered: [SourceRange(start: 0, end: 9)], words: Self.words, updatedAt: Date())
        let file = ProjectWordFile(hash: try talkHash, entries: [entry])
        try ProjectWordFile.encoder().encode(file).write(to: words.appendingPathComponent("\(try talkHash).json"))
        return folder
    }
}

/// A saved, headless project holding `state`, with no undo history.
@MainActor
func makeProject(_ name: String, in folder: URL, state: TimelineState) throws -> VideoEditProject {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let project = OpenProjects.shared.newProject(savingAs: folder.appendingPathComponent(name), placement: .background) else {
        throw AIToolError("could not create \(name): \(OpenProjects.shared.failure ?? "unknown")")
    }
    project.restoreTimeline(state)
    project.effectiveUndoManager?.removeAllActions()
    guard project.saveNow() else { throw AIToolError("could not save \(name)") }
    return project
}
