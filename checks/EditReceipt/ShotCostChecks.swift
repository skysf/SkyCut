import CryptoKit
import Foundation
import SrtFlowCore
import SrtFlowShared
@testable import SrtFlow

private typealias S = ShotCase

// What code shots may cost a round of edits, pinned as counted work and never as time (docs/bugfixes/2026-12-19-code-shots-slowed-every-round.md:
// before it was merged, block 2 made every round of plain edits 0.15 s slower):
// - a snapshot names each shot's page once, so a receipt names it once for each timeline it looks at (before, after, every fix tried),
//   and under the name it always had (the person's hands-off ranges in a project file are kept by it);
// - a change with nothing tied and nothing cut looks through the clips three times for ties and makes no list of them; one in a project
//   with ties makes none either, nor one that moves a shot and all that follows it; finding a clip by its id makes none;
// - a clip is lighter to copy and compare than before code shots: its record and its tie sit behind one reference each (Boxed).

@MainActor
func runShotCostChecks(_ checks: Checks, media: Media) async throws {
    // 33 code shots end to end on V2, as many as the film this was measured on has, and a sound that starts hard under one of them.
    var state = S.plain(media)
    state.overlayTracks = [EditLane(clips: (0..<33).map { S.shot(at: Double($0) * 5) })]
    let named = Counter()
    EditAssetKeys.namedPageForChecks = { named.add() }
    defer { EditAssetKeys.namedPageForChecks = nil }
    let snapshot = EditSnapshotAdapter.snapshot(of: state, keys: EditAssetKeys())
    checks.require(snapshot.shots.count == 33 && named.count == 33, "a snapshot names each of 33 pages once: \(named.count) for \(snapshot.shots.count) shots")
    named.reset()
    var after = state
    after.audioTracks = [EditLane(clips: [EditClip(sourceURL: media.talk, isAudioOnly: true, sourceStart: 0.6, sourceDuration: 2, timelineStart: 1)])]
    let fixing = EditReceiptAnalysis.Fixing(revision: "cost-r1", linkage: true, handsOff: ProjectHandsOff())
    let outcome = try await EditReceiptAnalysis.run(before: state, after: after, projectURL: nil, fixing: fixing)
    let tried = (outcome.fixes?.ready.count ?? 0) + (outcome.fixes?.held.count ?? 0)
    checks.require(tried > 0 && named.count == 33 * (2 + tried),
                   "a receipt names them once for each timeline it looks at: \(named.count) for 33 shots, two sides and \(tried) fix(es) tried")

    // The name itself: worked out the long way (the record as the project file writes it, but its provenance), and as it has always read.
    let shot = state.overlayTracks[0].clips[0], name = EditAssetKeys().key(for: shot).asset
    let page = shot.webMotion.map { EditSnapshotSettings.canonical($0, dropping: ["provenance"]) } ?? ""
    let digest = SHA256.hash(data: Data(page.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    checks.require(name == "motion:" + digest && name == "motion:a555d4fdc6e2cf1b84410ab6ab16f85c", "a page keeps the name saved ranges know it by: \(name)")
    checks.require(EditSnapshotSettings.clip(shot, picture: true) == EditSnapshotSettings.canonical(shot, dropping: EditSnapshotFields.notSettings(EditSnapshotFields.clip, for: .picture)),
                   "and its clip's settings read as they did with the record written and dropped")

    /// What `work` looks through and lists.
    func counted(_ work: () -> Void) -> ClipScan.Work {
        ClipScan.workForChecks = ClipScan.Work()
        defer { ClipScan.workForChecks = nil }
        work()
        return ClipScan.workForChecks ?? ClipScan.Work()
    }
    func settling(_ before: TimelineState, _ change: (inout TimelineState) -> Void) -> ClipScan.Work {
        var next = before
        change(&next)
        return counted { TimelineSettlement.settle(&next, after: before, linkage: true, deletesContent: false) }
    }
    // Every change of every project: was anything cut, is anything tied after it, was anything before it. Three lanes here.
    let lanes = 1 + after.overlayTracks.count + after.audioTracks.count
    let louder: (inout TimelineState) -> Void = { $0.audioTracks[0].clips[0].volume = 0.5 }
    let plain = settling(after, louder)
    checks.require(plain.looks == 3 * lanes && plain.lists == 0,
                   "with nothing tied or cut a settlement looks through the clips three times and lists them never: \(plain) at \(lanes) lanes")
    // With ties, an edit that moves no moment, and one that moves the shot with all that follows it.
    let tied = S.scene(media, shot: S.shot())
    let beside = settling(tied, louder)
    checks.require(beside.lists == 0 && beside.looks <= 16 * 3, "a project with ties lists its clips for no plain edit: \(beside)")
    let moved = settling(tied) { $0.overlayTracks[0].clips[0].timelineStart += 0.5 }
    checks.require(moved.lists == 0, "nor when a shot takes what is tied to it along: \(moved)")
    let last = after.audioTracks[0].clips[0].id
    checks.require(counted { _ = after.clip(with: last) }.lists == 0, "finding a clip by its id lists none")

    // 985 bytes before code shots, 1,177 with their fields inline.
    checks.require(MemoryLayout<EditClip>.size <= 800, "a clip is at most 800 bytes to copy; box a field few clips have (Boxed): \(MemoryLayout<EditClip>.size)")
    checks.require(MemoryLayout<CueMeta>.size <= 96, "and a line's record 96: \(MemoryLayout<CueMeta>.size)")
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
    func reset() { lock.withLock { value = 0 } }
}
