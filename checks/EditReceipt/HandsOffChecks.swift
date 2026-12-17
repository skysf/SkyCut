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

    // The person trims the tail from 8.5 to 7 s, then nudges it to 7.2 s right away: one burst, one edit.
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 7 } }
    _ = AIUndoGrouping.step(project.effectiveUndoManager) { project.perform { $0.mainClips[0].sourceDuration = 7.2 } }
    let trimmed = await ranges()
    checks.require(trimmed.count == 1 && trimmed.allSatisfy(isTake) && abs(trimmed[0].start - 7.2) < 1e-6 && abs(trimmed[0].end - 8.5) < 1e-6,
                   "the person's trim touches 7.2–8.5 s of the take, edge included: \(trimmed)")

    // Their undo and redo, and a saved state put back, bring back states that were there before: nothing new.
    project.effectiveUndoManager?.undo()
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
}
