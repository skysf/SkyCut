import Foundation
import SrtFlowShared

// MARK: - Recording what the person changed by hand, as hands-off ranges for every automatic fix (plan section 8)
//
// What it covers: per open project document, the person's hand edits (EditOrigin.hand) turned into hands-off ranges and kept
// with the project (`stored`, written into its file at format 42). A burst of hand edits (a drag's ticks, typing, several
// clicks) is one edit: it opens at the first hand change and closes once the person has rested `quiet` seconds with no
// gesture open, or when anything else commits (the AI's change, an undo or redo, a saved state put back): each of its undoable
// steps (a gesture's ticks are one) is then diffed with the shared snapshot code off the main thread (EditHandsOff.ranges) and
// what any of them touched is kept, so undoing one step never uncovers what an earlier step made; the media keyed by the
// content hashes this Mac remembers (a `stat` each, never reading a file; an unknown file by its path). The person's undo and
// redo and saved states put back are no new work: nothing is recorded for them (what they bring back was recorded when it was
// made). `settle` closes the edit in progress and waits for every diff (again for an edit landing meanwhile): every save (within
// its deadline: the writer counts the diffs as part of the write), a receipt's fixes and applying them call it first, so
// whatever the person did before is in the ranges. A new or opened document starts from its file's ranges (none
// for a new one); a range is never removed.
// What it doesn't: who made a change (EditOrigin), what an edit touched (EditHandsOff), applying fixes (EditFixApply).

@MainActor
final class HandsOffRecorder {
    private static var recorders: [String: HandsOffRecorder] = [:]

    static func of(_ project: VideoEditProject) -> HandsOffRecorder {
        if let recorder = recorders[project.shortID] { return recorder }
        let recorder = HandsOffRecorder(generation: project.documentGeneration)
        recorders[project.shortID] = recorder
        return recorder
    }

    /// The project closed: its ranges are in its file.
    static func forget(_ project: VideoEditProject) {
        recorders[project.shortID]?.generation = -1
        recorders[project.shortID] = nil
    }

    /// How long the person rests before a burst of hand edits counts as one edit and is diffed. The checks shorten it.
    static var quiet: TimeInterval = 1

    private var generation: Int
    private var ranges = ProjectHandsOff()
    /// The hand edit in progress: the timeline just before it, then after each of its undoable steps (a gesture's ticks are one
    /// step, its latest tick standing for it), so an undo of a later step never takes away what an earlier one touched.
    private var open: [TimelineState] = []
    /// The start of the gesture whose tick the last step is, while its ticks come.
    private var gesture: TimelineState?
    /// Closed hand edits waiting to be diffed, each with the document it belongs to (a diff of another one is dropped).
    private var waiting: [(before: TimelineState, after: TimelineState, generation: Int)] = []
    private var diffing: Task<Void, Never>?
    private var resting: Task<Void, Never>?

    private init(generation: Int) {
        self.generation = generation
    }

    /// The ranges of the project's current document.
    func stored(for project: VideoEditProject) -> ProjectHandsOff {
        follow(project)
        return ranges
    }

    /// A document was opened (its file's ranges) or started anew (none): what was recorded or on its way is dropped.
    func adopt(_ stored: ProjectHandsOff, for project: VideoEditProject) {
        generation = project.documentGeneration
        ranges = stored
        open = []
        gesture = nil
        waiting = []
        resting?.cancel()
        resting = nil
    }

    /// A change committed to the project (VideoEditProject.documentDidChange), `previous` the timeline it replaced.
    func noteCommit(from previous: TimelineState, origin: EditOrigin, project: VideoEditProject) {
        follow(project)
        switch origin {
        case .hand:
            if open.isEmpty { open = [previous] }
            // A tick of the gesture the last step came from replaces it; any other change is a step of its own (Codex CXRCPT5
            // finding 4: 8.5 → 7 → 7.2 s, then ⌘Z back to 7 s, leaves the person's 7 s edge protected too).
            let tick = project.liveEditOrigin
            if tick != nil, tick == gesture { open[open.count - 1] = project.state } else { open.append(project.state) }
            gesture = tick
            rest(project)
        case .ai, .history, .restore:
            // The hand edit in progress ended where this change began.
            closeOpen(project)
        }
    }

    /// Every hand edit so far is in `stored` once this returns true, with no wait before the caller takes its snapshot: the edit
    /// in progress closes and every diff is waited for, again for an edit landing meanwhile, until the timeline, the document and
    /// the ranges agree (Codex CXRCPT5 finding 3). false once `end` (system uptime) passed with a diff still running (a media
    /// file's `stat` held by a stalled drive, finding 8): the diff goes on.
    @discardableResult
    func settle(_ project: VideoEditProject, until end: TimeInterval = .infinity) async -> Bool {
        while true {
            follow(project)
            closeOpen(project)
            guard let running = diffing else { return true }
            let left = end.isFinite ? end - ProcessInfo.processInfo.systemUptime : nil
            guard await ProjectFileWriter.ended(running, within: left) else { return false }
        }
    }

    /// The project's hand-edit diffs still running, if any (its writer counts them as part of a save); nil without a recorder.
    static func settling(_ project: VideoEditProject) -> Task<Void, Never>? {
        recorders[project.shortID]?.diffing
    }

    // MARK: Inside

    /// A recorder of another document than the project's current one starts over (the generation moved without `adopt`).
    private func follow(_ project: VideoEditProject) {
        guard generation != project.documentGeneration else { return }
        adopt(ProjectHandsOff(), for: project)
    }

    private func rest(_ project: VideoEditProject) {
        resting?.cancel()
        resting = Task { [weak self, weak project] in
            try? await Task.sleep(nanoseconds: UInt64(Self.quiet * 1_000_000_000))
            guard !Task.isCancelled, let self, let project else { return }
            // A gesture still open (a trim being dragged) is the same edit: wait for it to end.
            if project.liveEditOrigin != nil { return self.rest(project) }
            self.closeOpen(project)
        }
    }

    /// The hand edit in progress ends: each of its steps is diffed, and what any of them touched is kept.
    private func closeOpen(_ project: VideoEditProject) {
        let steps = open
        open = []
        gesture = nil
        for (before, after) in zip(steps, steps.dropFirst()) { enqueue(before, after, project) }
    }

    private func enqueue(_ before: TimelineState, _ after: TimelineState, _ project: VideoEditProject) {
        guard before != after else { return }
        waiting.append((before, after, generation))
        guard diffing == nil else { return }
        // One diff at a time; an edit closed while one runs waits for it. Each lands only in its own document.
        diffing = Task { [weak self, weak project] in
            while let self, let next = self.waiting.first {
                self.waiting.removeFirst()
                let found = await Self.diff(next.before, next.after)
                guard self.generation == next.generation, let project else { continue }
                self.add(found, project)
            }
            self?.diffing = nil
        }
    }

    private func add(_ found: [HandsOffRange], _ project: VideoEditProject) {
        guard !found.isEmpty else { return }
        let merged = Self.stored(EditHandsOff.merged(Self.shared(ranges) + found))
        guard merged != ranges else { return }
        ranges = merged
        // Dirty, so the file gets them: the hand edit's own autosave is still pending (it waits for this diff: `settle`).
        project.noteUnsavedChange()
    }

    /// What one hand edit touched (`touched`; a seam: the checks pass a media drive whose `stat` is slow).
    nonisolated(unsafe) static var diff: @Sendable (TimelineState, TimelineState) async -> [HandsOffRange] = { await touched($0, $1) }

    /// What one hand edit touched, off the main thread: both timelines keyed by the hashes this Mac remembers, snapshot and diffed.
    nonisolated static func touched(_ before: TimelineState, _ after: TimelineState) async -> [HandsOffRange] {
        await Task.detached(priority: .utility) {
            let keys = EditAssetKeys.remembered(for: [before, after])
            let tolerances = EditReceiptAnalysis.tolerances
            let diff = EditDiff.make(before: EditSnapshotAdapter.snapshot(of: before, keys: keys),
                                     after: EditSnapshotAdapter.snapshot(of: after, keys: keys), tolerances: tolerances)
            return EditHandsOff.ranges(diff)
        }.value
    }

    // MARK: Stored ↔ shared values

    nonisolated static func shared(_ stored: ProjectHandsOff) -> [HandsOffRange] {
        stored.ranges.map { HandsOffRange(asset: $0.asset, file: $0.file, source: SourceSpan(start: $0.start, end: $0.end)) }
    }

    nonisolated static func stored(_ ranges: [HandsOffRange]) -> ProjectHandsOff {
        ProjectHandsOff(ranges: ranges.map { .init(asset: $0.asset, file: $0.file, start: $0.source.start, end: $0.source.end) })
    }

    /// The ranges as a fix is checked against them, off the main thread: a range kept by path whose file this Mac now knows the
    /// content of takes that identity; one whose file is gone can't be placed (asset "": it meets every asset over its seconds).
    nonisolated static func placed(_ stored: ProjectHandsOff) -> [HandsOffRange] {
        shared(stored).map { range in
            guard range.asset.hasPrefix("path:") else { return range }
            var placed = range
            let url = URL(fileURLWithPath: String(range.asset.dropFirst("path:".count)))
            if let hash = EditContentHashes.shared.known(url) {
                placed.asset = "sha256:" + hash
            } else if !FileManager.default.fileExists(atPath: url.path) {
                placed.asset = ""
            }
            return placed
        }
    }
}
