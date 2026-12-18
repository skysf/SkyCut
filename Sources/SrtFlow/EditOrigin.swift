import Foundation

// MARK: - Who made a change to a project's timeline: the AI (in which round) or the person (edit receipt plan section 8)
//
// What it covers: the origin of every change that reaches `VideoEditProject.state` (its one writer passes the state it replaces
// to `documentDidChange(from:)`, which asks here). The AI's: a change under an AI call context for this project
// (`AICallContext.current`, inherited by the tasks a call starts; queued work restores its caller's), with the round that call
// ran in (`AICallContext.round`). Everything else is the person's: a hand edit (drafts included: they are settled with no AI
// context), the person's undo or redo (the undo manager putting back a state that was there before), or a saved state put back
// by `restoreTimeline` outside an AI call (the banner's Undo This Round, going back to a version from the Versions sheet).
// What it doesn't: what the round does with it (AIRound.noteCommit: B139), what becomes hands-off (HandsOffRecorder).

enum EditOrigin: Equatable {
    /// The AI's work for this project: a tool's own change, or a job it started landing later. `round` names the round the call
    /// ran in (nil: a context not bound to a round).
    case ai(round: Int?)
    /// A hand edit: new work by the person.
    case hand
    /// The person's undo or redo: a state that was there before, no new work.
    case history
    /// A saved state put back outside an AI call: no new work, but not a round's own change either.
    case restore

    /// The origin of the change being committed to `project` right now.
    @MainActor static func of(commitOn project: VideoEditProject) -> EditOrigin {
        if let context = AICallContext.current, context.project == project.shortID { return .ai(round: context.round) }
        if let manager = project.effectiveUndoManager, manager.isUndoing || manager.isRedoing { return .history }
        return restoreDepth > 0 ? .restore : .hand
    }

    @MainActor private static var restoreDepth = 0

    /// Runs `body`, a saved timeline put back as it was (`VideoEditProject.restoreTimeline`), with its change marked as
    /// restored rather than a hand edit.
    @MainActor static func restoring<T>(_ body: () throws -> T) rethrows -> T {
        restoreDepth += 1
        defer { restoreDepth -= 1 }
        return try body()
    }
}
