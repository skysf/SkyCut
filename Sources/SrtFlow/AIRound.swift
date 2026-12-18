import Combine
import Foundation
import SrtFlowCore

// MARK: - 一个工程上 AI 的「这一轮」：谁在剪、改了几处、用户按了停止没有
//
// 管什么：横幅上那点状态（`@Published`，只有这个工程窗口里的横幅订阅）、「撤销这一轮」的快照、停止之后拒绝调用的那段时间。
// **每个工程一份**（2026-10-17 起，docs/plans/2026-10-17-multi-project-ai-editing.md 板 4、E 节）：剪 5 条时停一条，别的照剪；
// 撤销这一轮只退这个工程上这一轮的改动。由 `AISession.round(for:)` 发、按短 id 认（短 id 这一次运行里不重用）。
// 不管什么：看得见还是后台、要用户点头的问题和要用户动手的那句话（全 App 一份，`AISession`）；工具怎么做（AI*Tools）。
// 产品口径：docs/plans/2026-09-27-mcp.md 第 9、10 条；长期约束：docs/architecture/ai-control-mcp.md 第五节。
//
// **「一轮」按时间划分**：服务器看不到对话，只能这么判断 —— AI 开始改这个工程时开一轮，连续 `AISession.roundIdleSeconds` 秒
// 没有新调用就算这一轮结束（横幅换成「改了 N 处 · 撤销这一轮」）。这个会话不碰工程的调用（`get_job` 等导出）也算还在剪。
//
// **停止**：用户按下之后，AI 接下来落在这个工程上的调用一律回「用户按了停止」，直到它安静 `AISession.stopQuietSeconds` 秒 ——
// AI 收到拒绝会停下来问用户，用户再说话时已经过了这段时间，新的一轮照常开。这个工程在跑的任务当场取消（导出、生成字幕、翻译、
// upscale、生成；这个会话不碰工程的任务记在它最后打开的工程上，停那个工程时一起停）。
//
// **Saved versions** (2026-11-17, docs/architecture/project-versions.md): the first change of a round saves what the project looked
// like when the round began (`beforeVersion`, the id the AI and the banner name); the end of the round (idle or Stop) saves what it
// looks like then; "Undo This Round" saves the state it leaves first. Each only when the project changed since its newest version
// (ProjectVersionStore). In-memory "Undo This Round" stays as it was; the versions are what survive a restart and older rounds.

@MainActor
final class AIRound: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working
        case finished
        case stopped
    }

    /// 这一轮落在哪个工程上（短 id）。
    let projectID: String
    /// This round's id, new each time a round begins (never reused in a run): the router puts it in the call's context
    /// (`AICallContext.round`), and a landing counts as this round's only with it (Codex CXRCPT3 A).
    private(set) var id = 0
    private static var lastID = 0

    @Published private(set) var phase: Phase = .idle
    /// 横幅上的客户端名字（「Claude」「Codex」……）。
    @Published private(set) var clientName = ""
    /// 这一轮改了几处（每个改动工程的调用算一处）。
    @Published private(set) var changeCount = 0
    /// The edit receipt's fixes applied in this round, by the AI (`edit_clips apply_fixes`) or the person ("Fix these"): the
    /// popover's "Fixed" (a later read starts with none applied, so the round keeps the count until the next round starts).
    @Published private(set) var fixedCount = 0
    /// The saved version that holds this round's starting point (v3), once the round's first change saved it. nil before that, and
    /// when there is none (the project was empty when the round began, or it could not be written). An id of the project's folder of
    /// versions as it is now: when the project file moves, the starting point is saved again in the new folder (`projectMoved`).
    @Published private(set) var beforeVersion: String?
    /// The folder of versions `beforeVersion` was saved in (its name): the id names that file only there (`startingVersion`).
    private var beforeFolder: String?
    /// When the starting point was first saved: its copy in another folder keeps that date (a `since` read trusts no media file
    /// touched after it, EditAssetKeys).
    private var beforeSavedAt: Date?
    /// Saving the starting point is done (or impossible); a never-saved project is retried once the router saved it.
    private var beforeVersionSettled = false

    private var snapshot: TimelineState?
    /// 快照属于工程的哪一次打开（主窗口那个的内容被换掉了，快照就没意义了）。
    private var snapshotGeneration: Int?
    /// The timeline as the AI's last change of this round left it (its own jobs' later landings included: `noteLanding`): the
    /// AI's own `undo round=true` is refused when the timeline differs from it now, since restoring the snapshot would also
    /// take back what someone else changed after it (Codex CXRCPT1 finding 1).
    private var leftByAI: TimelineState?
    /// A change that is not this round's own landed since the round began: a hand edit, a saved state put back, or a job of
    /// another round (EditOrigin). Restoring the snapshot would take it back too, so neither `undo round=true` nor the banner's
    /// Undo This Round undoes the round as a whole (B139: an AI edit, a hand edit, another AI edit; or an earlier round's job
    /// landing inside this round, which the next AI change used to absorb). The person's undo and redo don't count: they only
    /// put back states that were there before.
    @Published private(set) var othersChanged = false
    /// SkyCut's own time in this round (AIRoundTime: its calls and jobs, overlaps once, the waits for a turn apart).
    var time = RoundTime()
    /// A round began on this document (`beginIfNeeded`): get_status shows the latest one, with its numbers, until the next one
    /// begins, and none before the first, as after a fresh open (Codex CXRCPT7 finding 4).
    private(set) var began = false
    private var lastCallAt = Date.distantPast
    private var idleTask: Task<Void, Never>?

    init(projectID: String) {
        self.projectID = projectID
    }

    /// 这一轮的快照是不是这个工程的这一次打开（代号全 App 不重号，`DocumentGenerations`）。
    func canUndoRound(_ project: VideoEditProject) -> Bool {
        snapshot != nil && changeCount > 0 && belongs(to: project)
    }

    /// The round began on the document open in `project` now: another file opened into its window keeps the short id, and
    /// so this round, but none of the round's versions or receipts are that document's.
    func belongs(to project: VideoEditProject) -> Bool { snapshotGeneration == project.documentGeneration }

    // MARK: 调用进来

    /// 用户按了停止、AI 还在连续调用这个工程：回这一句。安静够久了就放行（新的一轮）。
    func refusalAfterStop() -> String? {
        guard phase == .stopped else { return nil }
        let quiet = Date().timeIntervalSince(lastCallAt)
        lastCallAt = Date()
        if quiet < AISession.stopQuietSeconds {
            return "The user pressed Stop on project \(projectID) in SkyCut. Nothing was changed. "
                + "Stop calling tools for it and ask the user what to do next."
        }
        phase = .idle
        return nil
    }

    /// 一个落在这个工程上的调用进来了。
    func noteCall(client: String?) {
        lastCallAt = Date()
        if let client, !client.isEmpty { clientName = AISession.displayName(for: client) }
        if phase == .working { scheduleRoundEnd() }
    }

    /// 剪它的会话还在调用（不碰工程的：等导出、看文件……）：这一轮还没完。
    func noteActivity() {
        if phase == .working { scheduleRoundEnd() }
    }

    /// 要改工程之前调：没在一轮里就开一轮，先把此刻的时间线存下来（「撤销这一轮」退回到这里）。A round still working on another
    /// document (the person opened a file into the window meanwhile: nothing rebased it) begins again for this one (CXRCPT9 finding 1).
    func beginIfNeeded(project: VideoEditProject) {
        guard phase != .working || !belongs(to: project) else { return }
        startOver(from: project)
        phase = .working
        began = true
        scheduleRoundEnd()
    }

    /// Fixes of the edit receipt landed in this round (EditFixApply).
    func noteFixed(_ count: Int) {
        if count > 0 { fixedCount += count }
    }

    func noteChange() {
        changeCount += 1
        if let project = OpenProjects.shared.project(shortID: projectID), project.documentGeneration == snapshotGeneration {
            leftByAI = project.state
        }
        settleBeforeVersion()
    }

    /// A change committed to the project's timeline, with who made it (VideoEditProject.documentDidChange). This round's own work
    /// (a tool's own perform, or a job it started landing later: `AICallContext` naming this round) moves what the AI left;
    /// anyone else's marks the round as changed by others (`othersChanged`); the person's undo and redo change neither.
    func noteCommit(from previous: TimelineState, project: VideoEditProject, origin: EditOrigin) {
        guard snapshot != nil, project.documentGeneration == snapshotGeneration else { return }
        switch origin {
        case .ai(let round) where round == id: noteLanding(from: previous, project: project)
        case .history: return
        case .ai, .hand, .restore: if !othersChanged { othersChanged = true }
        }
    }

    /// When the timeline was as the AI left it just before this round's own change, what it left is now this. A change landing
    /// on someone else's edit doesn't cover that edit (the refusal still sees it).
    private func noteLanding(from previous: TimelineState, project: VideoEditProject) {
        guard let leftByAI, previous == leftByAI else { return }
        self.leftByAI = project.state
    }

    /// Someone else changed the timeline after the AI's last change of this round (a hand edit while the AI waited).
    func changedSinceAIChange(_ project: VideoEditProject) -> Bool {
        guard let leftByAI, project.documentGeneration == snapshotGeneration else { return false }
        return project.state != leftByAI
    }

    /// Why the round can't be undone as a whole now (nil: it can, or there is nothing to undo). Others changed the project
    /// during it (B139), or the person is typing over a change that the round's starting point would not make whole (that draft
    /// could only be dropped: CXRCPT6 finding 3): refused for the AI and for the banner alike. The AI's own `undo round=true` is
    /// also refused when the timeline differs from how its last change left it (CXRCPT1 finding 1: the person's undo, a repair).
    func undoRefusal(_ project: VideoEditProject, byAI: Bool) -> RoundUndoRefusal? {
        guard canUndoRound(project), let snapshot else { return nil }
        if othersChanged { return .othersChanged }
        if project.typingOverAChange(goingBackTo: snapshot) { return .typing }
        if byAI, changedSinceAIChange(project) { return .changedAfterAI }
        return nil
    }

    /// The round's first change: save the starting point as a version (only when the project changed since its newest version;
    /// that one is reused otherwise). Called again by the router after it saved a never-saved project (AIRoundVersions.reporting).
    func settleBeforeVersion() {
        guard !beforeVersionSettled, changeCount > 0, let snapshot, let snapshotGeneration,
              let project = OpenProjects.shared.project(shortID: projectID),
              project.documentGeneration == snapshotGeneration else { return }
        let saved = ProjectVersionStore.for(project).save(snapshot, kind: .beforeRound)
        // Untitled: no place for versions yet, try again once it has a file. Empty or failed: no starting version this round.
        guard saved != .notSaved(.untitled) else { return }
        beforeVersion = saved.version?.id
        beforeFolder = saved.version?.url.deletingLastPathComponent().lastPathComponent
        beforeSavedAt = saved.version?.savedAt
        beforeVersionSettled = true
    }

    /// The round's starting version for `project` now (get_status, the AI's result, the banner, the popover's read): only for the
    /// document the round began on, and only while its versions are kept in the folder it was saved in. A project reached through
    /// a symbolic link keeps its path when its file moves, but its folder follows what the path resolves to, where the id names
    /// another version or none (Codex CXRCPT9 finding 2): none until a save that follows the move carries it (`projectMoved`).
    func startingVersion(of project: VideoEditProject) -> String? {
        guard belongs(to: project), let beforeVersion,
              beforeFolder == ProjectVersionStore.for(project).folder?.lastPathComponent else { return nil }
        return beforeVersion
    }

    /// The project's file moved (Save As, a save that followed the moved file): its versions are kept in another folder now,
    /// where the starting version's id names another version (the new folder's v1 may be this round's end) or none. The starting
    /// point is saved there again, dated when it was first saved, and named; when that fails the round has none (no receipt,
    /// no before_round_version): never a version of another folder (Codex CXRCPT7 finding 1).
    func projectMoved(_ project: VideoEditProject) {
        guard beforeVersion != nil, let snapshot, belongs(to: project) else { return }
        let saved = ProjectVersionStore.for(project).save(snapshot, kind: .beforeRound, datedAt: beforeSavedAt).version
        beforeVersion = saved?.id
        beforeFolder = saved?.url.deletingLastPathComponent().lastPathComponent
    }

    /// AI 刚开 / 建好这个工程（或者往主窗口里装了别的内容）：快照换成它此刻的样子，「撤销这一轮」只退之后的改动。The document that is
    /// open already, opened again, changes nothing: its latest round, finished or still working, keeps its numbers, its receipt,
    /// its starting version, its id and Undo This Round (they went to zero with the phase kept: Codex CXRCPT7 finding 4; a working
    /// round restarted, and its earlier jobs then landed as another round's). Another document (or a fresh project) has no round
    /// of its own until one begins: a round still working on the document before (closed, another opened in its window within
    /// the idle period) goes back to idle with its idle end, so the new document's first change begins its round, the snapshot
    /// and the time from then (Codex CXRCPT9 finding 1: its first export counted for the inherited round, whose snapshot came
    /// before the person's own changes).
    func rebase(project: VideoEditProject) {
        guard !belongs(to: project) else { return }
        idleTask?.cancel()
        if phase == .working { phase = .idle }
        began = false
        startOver(from: project)
    }

    private func startOver(from project: VideoEditProject) {
        Self.lastID += 1
        id = Self.lastID
        snapshot = project.state
        snapshotGeneration = project.documentGeneration
        leftByAI = nil
        if othersChanged { othersChanged = false }
        changeCount = 0
        if fixedCount != 0 { fixedCount = 0 }
        time = RoundTime()
        if beforeVersion != nil { beforeVersion = nil }  // published: the toolbar observes this round
        beforeFolder = nil
        beforeSavedAt = nil
        beforeVersionSettled = false
    }

    // MARK: 用户的按钮

    func stop() {
        let changed = phase == .working && changeCount > 0
        phase = .stopped
        lastCallAt = Date()
        idleTask?.cancel()
        AIJobs.shared.cancel(stoppingWith: projectID)
        if changed { saveEndVersion() }
    }

    /// 把工程退回这一轮开始之前（一步，可以再 ⌘Z 回来）。**原样**换回快照：不走 `perform`，那里收尾的磁吸 / 联动会把
    /// 快照再改一遍（docs/bugfixes/2026-10-02-undo-round-repacks-v1.md）。Not when others changed the project during the round
    /// (B139): that would take their changes back too (`undoRefusal`).
    @discardableResult
    func undoRound(project: VideoEditProject) -> Bool {
        // What the person is still typing (a draft, a field) is settled first, as theirs and as an undo step of its own
        // (CXRCPT6 finding 4): it then counts as someone else's change and the round is refused, never taken back with it nor
        // dropped (Codex CXRCPT5 finding 5). A draft typed over a change since it began would be dropped by settling: it is left
        // pending, and the round goes back only when its starting point puts back the text the draft began on, so the draft
        // commits right after, as the person's own undo step (CXRCPT6 finding 3, CXRCPT8 finding 2); otherwise the round is refused.
        guard let snapshot, !project.typingOverAChange(goingBackTo: snapshot) else { return false }
        project.settleTypingBeforeRestore()
        guard canUndoRound(project), undoRefusal(project, byAI: false) == nil else { return false }
        // What the round made stays reachable after a restart: it becomes a version before the project goes back.
        ProjectVersionStore.for(project).save(project.state, kind: .beforeGoingBack)
        // One step, closed before the typing's; none when the timeline already is the start (an empty group is a ⌘Z doing nothing).
        if project.state != snapshot { AIUndoGrouping.step(project.effectiveUndoManager) { project.restoreTimeline(snapshot) } }
        changeCount = 0
        if fixedCount != 0 { fixedCount = 0 }
        leftByAI = nil
        if othersChanged { othersChanged = false }   // the restore itself, outside an AI call, marked it
        if phase == .finished { phase = .idle }
        project.commitTypingAfterRestore()
        return true
    }

    func dismiss() {
        guard phase != .working else { return }
        phase = .idle
    }

    private func scheduleRoundEnd() {
        idleTask?.cancel()
        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AISession.roundIdleSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.finishRound()
        }
    }

    /// No call for `roundIdleSeconds`: the round is over. A round that changed the project saves what it looks like now.
    func finishRound() {
        guard phase == .working else { return }
        phase = changeCount > 0 ? .finished : .idle
        if changeCount > 0 { saveEndVersion() }
    }

    /// The round's end state as a version: only for the document the round began on (the user may have opened another file into
    /// the main window meanwhile), and only when it differs from the newest version.
    private func saveEndVersion() {
        guard let project = OpenProjects.shared.project(shortID: projectID),
              project.documentGeneration == snapshotGeneration else { return }
        ProjectVersionStore.for(project).save(project.state, kind: .afterRound)
    }
}

/// Why a round can't be undone as a whole (`AIRound.undoRefusal`).
enum RoundUndoRefusal: Equatable {
    /// Others changed the project during the round: a hand edit, a saved state put back, a job of another round (B139).
    case othersChanged
    /// The timeline differs from how the AI's last change left it (the AI's own undo round=true only).
    case changedAfterAI
    /// The person is typing in a subtitle or a marker note that changed since they began, and going back would not put back
    /// what they began on (VideoEditProject.typingOverAChange(goingBackTo:)).
    case typing

    /// What the AI is told (undo round=true), and its status.
    var message: String {
        switch self {
        case .othersChanged:
            return "This round can't be undone as a whole: the project was also changed during it by someone else (the user "
                + "edited it, or a job started in an earlier round landed), and undo round=true would take that back too. "
                + "Nothing was changed. Ask the user what to undo."
        case .changedAfterAI:
            return "The project was changed after your last edit in this round (the user edited it, or a job started "
                + "in an earlier round landed), so undo round=true would take that back too. Nothing was changed. "
                + "Ask the user what to undo."
        case .typing:
            return Self.typingMessage("undoing the round")
        }
    }

    var status: String {
        switch self {
        case .othersChanged: return "changed_during_round"
        case .changedAfterAI: return "changed_after_round"
        case .typing: return Self.typingStatus
        }
    }

    /// The person's typing pending over a change: what the AI is told when `doing` (undoing the round, going back to a version)
    /// would drop it, and its status. Never "once they finished typing": ending the field drops that draft (its compare-and-set
    /// fails over the change), so the person copies it first (the banner says so too: Codex CXRCPT8 finding 3).
    static func typingMessage(_ doing: String) -> String {
        "The user is typing in a subtitle or a marker note that changed after they began, and \(doing) now would drop what "
            + "they typed. Nothing was changed. Tell the user to copy what they typed before leaving the field, wait until they "
            + "say it is safe, then try again."
    }

    static let typingStatus = "user_typing"
}

extension AICallContext {
    /// This call's context inside `round`: what the call and the jobs it starts commit counts as that round's own
    /// (`AIRound.noteCommit`), and their time counts for it while it is working now (`timingRound`, AIRoundTime). The router binds
    /// it once per call, at its turn, after the call's round has begun.
    @MainActor func within(_ round: AIRound) -> AICallContext {
        var context = self
        context.round = round.id
        context.timingRound = round.phase == .working ? round.id : nil
        return context
    }
}
