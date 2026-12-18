import Foundation
import SrtFlowCore
import SrtFlowMCPKit
import SrtFlowShared
@testable import SrtFlow

// Hands-off ranges recorded from real commits (HandsOffRecorder; edit receipt plan section 8): the person's hand edit is diffed
// with the shared snapshot code into the media it touched; the AI's changes, the person's undo and redo and a saved state put
// back record nothing; a burst of hand edits is one edit; the ranges go into the project file (format 42) with the save that
// settles them, and come back when it opens; a range kept by path takes the file's identity once known, and one whose file is
// gone can't be placed.

@MainActor
func runHandsOffChecks(_ checks: Checks, media: Media) async throws {
    HandsOffRecorder.quiet = 0.05
    let folder = media.work.appendingPathComponent("hands-off", isDirectory: true)
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("HandsOff.skycut", in: folder, state: start)
    defer { _ = OpenProjects.shared.close(project) }
    let recorder = HandsOffRecorder.of(project)
    func ranges() async -> [ProjectHandsOff.Range] {
        await recorder.settle(project)
        return recorder.stored(for: project).ranges
    }
    let talk = media.talk.standardizedFileURL.path
    func isTake(_ range: ProjectHandsOff.Range) -> Bool {
        range.file == talk && (range.asset == "path:" + talk || range.asset.hasPrefix("sha256:"))
    }
    checks.require(await ranges().isEmpty, "a project nobody edited by hand has no hands-off ranges")

    // The AI's change (its call context for this project) is not the person's.
    let context = AICallContext(project: project.shortID).within(AISession.shared.round(for: project))
    AICallContext.$current.withValue(context) {
        _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 8.5 } }
    }
    checks.require(await ranges().isEmpty, "an AI change records nothing")

    // The person trims the tail from 8.5 to 7 s, then nudges it to 7.2 s right away: one burst, each undoable step kept, so the
    // 7 s edge of the first is protected too (Codex CXRCPT5 finding 4).
    let beforeTrims = project.state
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 7 } }
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 7.2 } }
    let trimmed = await ranges()
    checks.require(trimmed.count == 1 && trimmed.allSatisfy(isTake) && abs(trimmed[0].start - 7) < 1e-6 && abs(trimmed[0].end - 8.5) < 1e-6,
                   "the person's trims touch 7–8.5 s of the take, both edges included: \(trimmed)")

    // Their undo and redo, and a saved state put back, bring back states that were there before: nothing new. ⌘Z takes the
    // nudge back to the person's 7 s edge, which stays theirs: a click fade there is held, proposed and applied alike.
    project.effectiveUndoManager?.undo()
    await checkClickFadeHeld(checks, project: project, before: beforeTrims, tail: 7)
    project.effectiveUndoManager?.redo()
    project.restoreTimeline(start)
    checks.require(await ranges() == trimmed, "undo, redo and a restore record nothing new")

    // A fade the person puts on the head: its window.
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].fadeInDuration = 0.5 } }
    let faded = await ranges()
    checks.require(faded.contains { isTake($0) && $0.start == 0 && abs($0.end - 0.5) < 1e-6 }, "a fade touches its window: \(faded)")

    // Saved with the save that settles them, and read back when the project opens (format 42).
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].volume = 0.9 } }
    checks.require(await project.saveToFile() == .saved, "the project saves")
    guard let url = project.documentURL else { return checks.require(false, "the project has a file") }
    let loaded = try VideoEditProjectIO.load(from: url).handsOff
    checks.require(loaded == recorder.stored(for: project) && loaded.ranges.contains { isTake($0) && $0.start == 0 && $0.end >= 9 - 1e-6 },
                   "the save carried every hand edit so far, the volume change (the whole clip) included: \(loaded)")

    // A range kept by path is placed by the file's identity once this Mac knows it; one whose file is gone can't be placed.
    let gone = ProjectHandsOff(ranges: [.init(asset: "path:/nowhere/gone.mov", file: "/nowhere/gone.mov", start: 1, end: 2),
                                        .init(asset: "path:" + talk, file: talk, start: 3, end: 4)])
    _ = await EditContentHashes.shared.hash(media.talk, expecting: EditContentHashes.FileIdentity.of(media.talk))
    let placed = HandsOffRecorder.placed(gone)
    let talkHash = try media.talkHash
    checks.require(placed[0].asset.isEmpty && placed[1].asset == "sha256:" + talkHash,
                   "a missing file's range meets every asset; a known file's takes its identity: \(placed.map(\.asset))")
    try await checkSavesSettle(checks, media: media, folder: folder)
    try await checkSaveAsKeepsItsDocument(checks, media: media, folder: folder)
}

/// A click fade at the take's tail (`tail`, its media seconds), loud there, where the person's own edge is (hands-off): held
/// when proposed (EditFixes.propose) and in the dry run that would apply it (EditFixDryRun.run).
@MainActor
private func checkClickFadeHeld(_ checks: Checks, project: VideoEditProject, before: TimelineState, tail: Double) async {
    let after = project.state
    let keys = await Task.detached { EditAssetKeys.remembered(for: [before, after]) }.value
    let tolerances = EditReceiptAnalysis.tolerances
    let diff = EditDiff.make(before: EditSnapshotAdapter.snapshot(of: before, keys: keys),
                             after: EditSnapshotAdapter.snapshot(of: after, keys: keys), tolerances: tolerances)
    let placed = HandsOffRecorder.placed(HandsOffRecorder.of(project).stored(for: project))
    var cuts = EditCuts.exposed(diff).filter { $0.outgoing.map { abs($0.sourceTime - tail) < 1e-6 } == true }
    for index in cuts.indices { cuts[index].outgoing?.levelDB = -10 }
    let proposed = EditFixes.propose(diff: diff, cuts: cuts, words: .empty, sync: [], handsOff: placed)
    checks.require(!cuts.isEmpty && proposed.proposed.isEmpty && proposed.held.contains { $0.kind == .clickFade && $0.reason == .handsOff },
                   "a click fade at the person's edge restored by ⌘Z is held when proposed: \(proposed.proposed.map(\.fix)), \(proposed.held)")
    let clip = after.mainClips[0]
    let key = keys.key(for: clip)
    let fix = ReceiptFix(id: "f1", kind: .clickFade, track: "V1", at: clip.timelineEnd, clip: clip.id.uuidString, field: .fadeOut,
                         from: 0, to: tolerances.clickFade, word: nil, why: "")
    let proposal = FixProposal(fix: fix, asset: key.asset, file: key.file, media: SourceSpan(start: tail - tolerances.clickFade, end: tail))
    let inputs = EditFixDryRun.Inputs(keys: keys, words: .empty, roundBefore: diff.before, provenance: .init(), tolerances: tolerances,
                                      linkage: project.linkageEnabled, handsOff: placed)
    let dry = EditFixDryRun.run([proposal], on: after, base: nil, inputs: inputs)
    checks.require(dry.ready.isEmpty && dry.held.first?.reason == .handsOff,
                   "and held by the dry run that would apply it: \(dry.ready.map(\.fix)), \(dry.held)")
}

/// Every write carries the settled ranges, within its deadline (Codex CXRCPT5 findings 3 and 8, its table): Save As right
/// after a trim carries it; a save while another trim lands during its diff carries both; a diff held by a slow media drive
/// ends the save at its deadline with the project still dirty and busy for close, and the save goes on once the diff is in.
@MainActor
private func checkSavesSettle(_ checks: Checks, media: Media, folder: URL) async throws {
    var start = TimelineState()
    start.mainClips = [media.talkClip(to: 7)]
    let project = try makeProject("Saves.skycut", in: folder, state: start)
    let diff = HandsOffRecorder.diff, quiet = HandsOffRecorder.quiet
    defer {
        HandsOffRecorder.diff = diff
        HandsOffRecorder.quiet = quiet
        _ = OpenProjects.shared.close(project)
    }
    let talk = media.talk.standardizedFileURL.path
    func saved(_ url: URL?) -> (tail: Double?, ranges: [SourceSpan]) {
        guard let url, let loaded = try? VideoEditProjectIO.load(from: url) else { return (nil, []) }
        return (loaded.timeline.mainClips.first?.sourceDuration,
                loaded.handsOff.ranges.filter { $0.file == talk }.map { SourceSpan(start: $0.start, end: $0.end) })
    }
    func trim(_ tail: Double) {
        _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = tail } }
    }
    func covers(_ ranges: [SourceSpan], _ from: Double, _ to: Double) -> Bool {
        ranges.contains { $0.start <= from + 1e-6 && $0.end >= to - 1e-6 }
    }

    // Save As right after trimming 7 → 6 s, the hand edit still open: the new file carries 6–7 s.
    trim(6)
    let copy = folder.appendingPathComponent("Saved As.skycut")
    let savedAs = await project.saveAs(copy, replacing: false)
    checks.require(savedAs && covers(saved(copy).ranges, 6, 7), "Save As right after a trim carries its range: \(saved(copy))")

    // A save while another trim lands during its diff (each diff 0.3 s; the person's rest longer than both): 5–7 s, tail 5 s.
    HandsOffRecorder.diff = { before, after in
        try? await Task.sleep(nanoseconds: 300_000_000)
        return await HandsOffRecorder.touched(before, after)
    }
    HandsOffRecorder.quiet = 2
    trim(5.5)
    let landing = Task { @MainActor in
        try? await Task.sleep(nanoseconds: 100_000_000)
        _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 5 } }
    }
    let during = await project.saveToFile()
    _ = await landing.value
    let both = saved(project.documentURL)
    checks.require(during == .saved && both.tail.map { abs($0 - 5) < 1e-6 } == true && covers(both.ranges, 5, 7),
                   "a save while another trim lands carries both trims' ranges with the timeline it wrote: \(both)")

    // A media drive holding the diff (0.4 s) and a 10 ms deadline: the save ends at the deadline, the project stays dirty and
    // busy, close waits for the drive as for a stalled write, and the save goes on once the diff is in.
    HandsOffRecorder.diff = { before, after in
        try? await Task.sleep(nanoseconds: 400_000_000)
        return await HandsOffRecorder.touched(before, after)
    }
    trim(4.5)
    let asked = ProcessInfo.processInfo.systemUptime
    let late = await project.saveToFile(deadline: 0.01)
    let waited = ProcessInfo.processInfo.systemUptime - asked
    checks.require(late == .notResponding && waited < 0.25 && project.hasUnsavedChanges && project.fileWriter.isBusy,
                   "a diff held by a media drive ends the save at its deadline, dirty and busy (\(late), \(waited) s)")
    let closing = await project.prepareToClose(deadline: 0.01)
    checks.require(closing == .waitingForDrive, "close waits for the drive holding the diff, as for a write: \(closing)")
    let end = ProcessInfo.processInfo.systemUptime + 5
    while project.hasUnsavedChanges || project.fileWriter.isBusy, ProcessInfo.processInfo.systemUptime < end {
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    let after = saved(project.documentURL)
    checks.require(!project.hasUnsavedChanges && after.tail.map { abs($0 - 4.5) < 1e-6 } == true && covers(after.ranges, 4.5, 7),
                   "the save goes on once the diff is in, and marks the project saved: \(after)")
}

/// Save As never writes another document's timeline (Codex CXRCPT6 finding 1): an untitled project's Save As waits for its hand
/// edit's diff; meanwhile the person discards that document and opens another file in the same window. Nothing is written at
/// the place chosen for the untitled one, and the opened file keeps its own place.
@MainActor
private func checkSaveAsKeepsItsDocument(_ checks: Checks, media: Media, folder: URL) async throws {
    var other = TimelineState()
    other.mainClips = [media.talkClip(to: 3)]
    let opened = try makeProject("Opened later.skycut", in: folder, state: other)
    guard let openedURL = opened.documentURL else { return checks.require(false, "the other file exists") }
    _ = OpenProjects.shared.close(opened)
    let project = try makeProject("Reused window.skycut", in: folder, state: TimelineState())
    await project.startNewProject()   // saved and clean: an untitled, empty document in a window that had a file
    let diff = HandsOffRecorder.diff, untitled = ProjectCloseQuestions.untitled
    defer {
        _ = OpenProjects.shared.close(project)
        HandsOffRecorder.diff = diff
        ProjectCloseQuestions.untitled = untitled
    }
    HandsOffRecorder.diff = { before, after in
        try? await Task.sleep(nanoseconds: 500_000_000)
        return await HandsOffRecorder.touched(before, after)
    }
    ProjectCloseQuestions.untitled = { _ in .discard }
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips = [media.talkClip(to: 6)] } }
    let chosen = folder.appendingPathComponent("Chosen for the untitled one.skycut")
    let saving = Task { @MainActor in await project.saveAs(chosen, replacing: false) }
    try? await Task.sleep(nanoseconds: 100_000_000)
    checks.require(project.isUntitled && HandsOffRecorder.settling(project) != nil, "the Save As waits for the hand edit's diff")
    await project.openProject(at: openedURL)
    let savedAs = await saving.value
    checks.require(!savedAs && !FileManager.default.fileExists(atPath: chosen.path) && project.documentURL == openedURL
                   && project.state.mainClips.map(\.sourceDuration) == [3],
                   "a document opened while Save As waited is neither written to its place nor moved there "
                   + "(saved \(savedAs), \(project.documentURL?.lastPathComponent ?? "untitled"))")
}
