import Foundation
import SrtFlowCore
import SrtFlowShared
@testable import SrtFlow

// Identity and freshness (Codex CXRCPT1 finding 5, sweep (c); docs/architecture/edit-receipt.md, "Media identity"):
// - a file replaced in place between the baseline and the read is a change (or unproven), never unchanged;
// - a file renamed since the baseline is still the same file (its hash found by the file object);
// - a hash is given only for the file as it was frozen: a stale identity gets none;
// - the levels a cut is judged by come from the frozen version of the file: a reading of another version is unheard;
// - the waveform store stamps its readings the way EditContentHashes names a file object, only on a whole reading of a file
//   that didn't change while it was read (CXRCPT3 I).

@MainActor
func runIdentityChecks(_ checks: Checks, media: Media) async throws {
    let folder = media.work.appendingPathComponent("identity", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let manager = FileManager.default

    // Replaced in place: the baseline's identity was captured, then the file got other content at the same path.
    let replaced = folder.appendingPathComponent("replaced.mov")
    try? manager.removeItem(at: replaced)
    try manager.copyItem(at: media.talk, to: replaced)
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: replaced, sourceDuration: 9, timelineStart: 0, info: media.talkInfo)]
    let captured = await EditAssetKeys.capture(state).value
    try await Task.sleep(nanoseconds: 20_000_000)
    try Data(try Data(contentsOf: media.music).prefix(200_000)).write(to: replaced)
    let swapped = try await EditReceiptAnalysis.run(before: state, after: state, projectURL: nil, beforeIdentities: captured)
    checks.require(!swapped.receipt.isEmpty && swapped.receipt.unchanged.runs == 0,
                   "a file replaced in place since the baseline is never unchanged: \(swapped.receipt.summary)")
    checks.require(swapped.receipt.couldNotCheck.contains { $0.contains("replaced.mov") },
                   "and its unproven identity is named (\(swapped.receipt.couldNotCheck))")

    // Renamed since the baseline (a relink to the moved file): the same file object, so no change.
    let original = folder.appendingPathComponent("before-rename.mov"), renamed = folder.appendingPathComponent("after-rename.mov")
    for url in [original, renamed] { try? manager.removeItem(at: url) }
    try manager.copyItem(at: media.talk, to: original)
    var named = TimelineState()
    named.mainClips = [EditClip(sourceURL: original, sourceDuration: 9, timelineStart: 0, info: media.talkInfo)]
    let beforeRename = await EditAssetKeys.capture(named).value
    try manager.moveItem(at: original, to: renamed)
    var relinked = named
    relinked.mainClips[0].sourceURL = renamed
    let moved = try await EditReceiptAnalysis.run(before: named, after: relinked, projectURL: nil, beforeIdentities: beforeRename)
    checks.require(moved.receipt.isEmpty && moved.receipt.couldNotCheck.isEmpty,
                   "a file renamed since the baseline is the same file: no change (\(moved.receipt.summary))")

    // A file that can't be read on either side: matched, but never counted unchanged, and named.
    var missing = TimelineState()
    missing.mainClips = [EditClip(sourceURL: folder.appendingPathComponent("gone.mov"), sourceDuration: 9, timelineStart: 0,
                                  info: media.talkInfo)]
    let unread = try await EditReceiptAnalysis.run(before: missing, after: missing, projectURL: nil)
    checks.require(unread.receipt.unchanged.runs == 0 && unread.receipt.couldNotCheck.contains { $0.contains("gone.mov") },
                   "runs whose file can't be proven are not counted unchanged, and named (\(unread.receipt.summary))")

    // A hash only for the file as frozen.
    guard let stale = beforeRename.values.first else { return checks.require(false, "the rename's identity was captured") }
    let same = await EditContentHashes.shared.hash(renamed, expecting: stale.with(path: renamed))
    checks.require(same != nil, "the renamed file still is the frozen file object")
    try Data("changed".utf8).write(to: renamed)
    let changed = await EditContentHashes.shared.hash(renamed, expecting: stale.with(path: renamed))
    checks.require(changed == nil, "a file changed since its identity was frozen gets no hash")

    // since=<version>: a file put in place after the version was saved, even with an older modification time, is not the
    // version's file (Codex CXRCPT2 I): its status-change time says so.
    let versioned = folder.appendingPathComponent("versioned.mov")
    try? manager.removeItem(at: versioned)
    try manager.copyItem(at: media.talk, to: versioned)
    let savedAt = Date().timeIntervalSince1970 + 0.5
    try await Task.sleep(nanoseconds: 1_200_000_000)
    checks.require(EditAssetKeys.Identity.of(versioned)?.untouched(since: savedAt) == true, "a file untouched since the version is its file")
    try Data(try Data(contentsOf: media.music).prefix(50_000)).write(to: versioned)
    try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: savedAt - 100)], ofItemAtPath: versioned.path)
    checks.require(EditAssetKeys.Identity.of(versioned)?.untouched(since: savedAt) == false,
                   "a replacement with an older modification time is still touched after the version")

    // The levels: the waveform store's stamp is EditContentHashes' file object, and a stale one makes a side unheard.
    var take = TimelineState()
    take.mainClips = [media.talkClip()]
    let peaks = await AIListenFileAudio.waveform(of: media.talk, until: Date().addingTimeInterval(20))
    let stamp = await WaveformStore.shared.identity(of: media.talk)
    checks.require(peaks != nil && stamp != nil && stamp == EditAssetKeys.Identity.of(media.talk)?.objectKey,
                   "the waveform store stamps a reading with the file object EditContentHashes names (\(stamp ?? "none"))")
    checks.require(peaks?.fileIdentity == stamp, "and the reading itself carries it")
    // Codex CXRCPT3 I (the stream probe): a file that changes while it is read gives readings with no identity, the whole one
    // included (it used to be stamped and delivered before the store noticed). The read queue is held so the change lands
    // mid-read; a part of a reading carries none either.
    let moving = folder.appendingPathComponent("moving-\(UUID().uuidString).wav")
    try manager.copyItem(at: media.music, to: moving)
    let hold = DispatchSemaphore(value: 0)
    for _ in 0..<2 { MediaReadQueue.overview.addOperation { hold.wait() } }
    let stream = await WaveformStore.shared.peaks(for: moving)
    let touched = Result { try manager.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: moving.path) }
    hold.signal()
    hold.signal()
    try touched.get()
    var readings: [WaveformPeaks] = []
    for await reading in stream { readings.append(reading) }
    let cached = await WaveformStore.shared.identity(of: moving)
    checks.require(readings.last?.isComplete == true && readings.allSatisfy { $0.fileIdentity == nil } && cached == nil,
                   "a file changed during its read: no reading of it carries an identity "
                   + "(\(readings.map { "\($0.isComplete ? "whole" : "part"): \($0.fileIdentity ?? "none")" }), cached \(cached ?? "none"))")
    var ripple = take
    ripple.mainClips = [media.talkClip(from: 0, to: 3.05), media.talkClip(from: 5.95, to: 9, at: 3.05)]
    guard let current = EditAssetKeys.Identity.of(media.talk) else { return checks.require(false, "the take has an identity") }
    var old = current
    old.modified -= 60
    let frozenElsewhere = [media.talk.standardizedFileURL.path: old]
    let other = try await EditReceiptAnalysis.run(before: take, after: ripple, projectURL: nil,
                                                  beforeIdentities: frozenElsewhere, afterIdentities: frozenElsewhere)
    let sides = other.receipt.cuts.flatMap { [$0.outgoing, $0.incoming].compactMap { $0 } }
    checks.require(!sides.isEmpty && sides.allSatisfy { $0.verdict?.kind == .unverified && $0.verdict?.why?.contains("changed since") == true },
                   "levels read from another version of the file make each side unheard: \(sides.map { $0.verdict?.why ?? "-" })")
    checks.require(other.receipt.unchanged.runs == 0, "and nothing on an unproven file counts as unchanged")
    let unrecorded = try await EditReceiptAnalysis.run(before: take, after: ripple, projectURL: nil, beforeIdentities: [:], afterIdentities: [:])
    let blind = unrecorded.receipt.cuts.flatMap { [$0.outgoing, $0.incoming].compactMap { $0 } }
    checks.require(!blind.isEmpty && blind.allSatisfy { $0.verdict?.kind == .unverified && $0.verdict?.why?.contains("no record") == true },
                   "without a frozen identity for the file the levels are never trusted: \(blind.map { $0.verdict?.why ?? "-" })")
}

extension EditAssetKeys.Identity {
    /// The same file object under another path (a rename).
    func with(path url: URL) -> Self {
        var copy = self
        copy.path = url.standardizedFileURL.path
        return copy
    }
}
