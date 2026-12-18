import Foundation
import SrtFlowShared

// MARK: - The AI banner popover's receipt of the round (edit receipt plan section 9)
//
// What it covers: per open project, what the popover shows below "made N changes": its own read of the whole round, `since`
// the round's saved "before" version (AIRound.beforeVersion), through the one read the AI's get_timeline changes=true uses
// (EditReceiptTool.read, which leaves the AI's rolling baseline alone for a `since` read and keeps the popover's fixes apart
// from the AI's: EditFixLedger). It is kept until the next round starts. A read starts only when the person opens the popover,
// and only when there is no popover read of the project as it is now (the timeline changed since, a new round began, another
// document is open); it waits its turn on the project's line, freezes what it reads and lets the line go, and analyses off
// the main thread. It is no AI call: nothing on the round is started, extended or noted, and it is no AI job. Meanwhile the
// popover says so quietly and the last receipt stays until the new one replaces it. A read still running when the popover
// closes is kept for the next open (its words go into the project's word index either way); once the project changes while
// the popover is closed it could only be thrown away, so it is cancelled (`projectChanged`). "Fix these" applies the
// popover's fixes (EditFixApply.fromBanner), keeps what it ended with until the popover closes, and reads again after fixes
// landed or a stale list.
// What it doesn't: the view (AIRoundReceiptView), applying (EditFixApply), the counts (EditReceiptCounts), playing spots
// (SpotPlayer).

@MainActor
final class RoundReceiptStore: ObservableObject {
    /// The round and document a read belongs to: a new round (or document) drops the last one's receipt.
    struct Round: Equatable {
        let id: Int
        let generation: Int
    }

    /// What the popover shows.
    struct Shown {
        var round: Round
        /// The latest completed read of this round (nil before the first).
        var receipt: EditReceipt?
        /// The timeline that read compared as "after": the project is as it is now while it still equals it.
        var after: TimelineState?
        var reading = false
        /// The last read could not make a receipt; the last receipt, if any, stays.
        var failed = false
        var fixing = false
        /// What the last "Fix these" ended with, until the popover closes.
        var fixed: EditFixApply.BannerOutcome?
    }

    @Published private(set) var shown: Shown?
    private var task: Task<Void, Never>?
    /// The timeline as it was when the running read was asked for.
    private var asked: TimelineState?
    private var isOpen = false
    /// A render's state (`show`): nothing is read.
    private var isStaged = false

    private static var stores: [String: RoundReceiptStore] = [:]

    static func of(_ project: VideoEditProject) -> RoundReceiptStore {
        if let store = stores[project.shortID] { return store }
        let store = RoundReceiptStore()
        stores[project.shortID] = store
        return store
    }

    static func existing(for project: VideoEditProject) -> RoundReceiptStore? { stores[project.shortID] }

    /// The project closed.
    static func forget(_ project: VideoEditProject) {
        stores[project.shortID]?.cancel()
        stores[project.shortID] = nil
    }

    /// Whether the round has a receipt to show: it finished (or was stopped) after changing the project, and its starting
    /// point was saved as a version to read since.
    static func showsReceipt(_ round: AIRound) -> Bool {
        (round.phase == .finished || round.phase == .stopped) && round.changeCount > 0 && round.beforeVersion != nil
    }

    // MARK: The popover

    /// The popover opened (or the round finished while it was open).
    func open(_ project: VideoEditProject) {
        isOpen = true
        refresh(project)
    }

    func close() {
        isOpen = false
        if shown?.fixed != nil { shown?.fixed = nil }
    }

    /// The project's timeline changed: a read nobody is looking at would be thrown away at the next open, so it stops now.
    func projectChanged() {
        guard !isOpen, task != nil else { return }
        cancel()
    }

    /// "Fix these": the popover's latest fixes, then a read again when the project changed or the list was stale.
    func fix(_ project: VideoEditProject) {
        guard let current = shown, !current.fixing else { return }
        shown?.fixing = true
        shown?.fixed = nil
        Task { [weak self, weak project] in
            guard let project else { return }
            let outcome = await EditFixApply.fromBanner(project)
            guard let self, self.shown?.round == current.round else { return }
            self.shown?.fixing = false
            self.shown?.fixed = outcome
            switch outcome {
            case .applied, .refused(.staleRevision, _, _): self.refresh(project)
            case .refused: break
            }
        }
    }

    // MARK: Reading

    private func refresh(_ project: VideoEditProject) {
        guard !isStaged, let round = AISession.shared.existingRound(for: project), Self.showsReceipt(round),
              let version = round.beforeVersion else { return }
        let key = Round(id: round.id, generation: project.documentGeneration)
        if shown?.round != key {
            cancel()
            shown = Shown(round: key)
        }
        if task != nil, asked == project.state { return }   // a read of the project as it is now is on its way
        if task == nil, shown?.failed == false, let after = shown?.after, after == project.state { return }
        start(project, since: version, key: key)
    }

    private func start(_ project: VideoEditProject, since version: String, key: Round) {
        task?.cancel()
        asked = project.state
        shown?.reading = true
        task = Task { [weak self, weak project] in
            guard let project else { return }
            let result: Result<EditReceiptTool.Read?, Error> = await AIToolRouter.shared.onProjectLine(project, tool: "round_receipt") {
                do {
                    try Task.checkCancellation()   // cancelled while it waited its turn: nothing frozen, nothing read
                    return .success(try await EditReceiptTool.read(project, since: version, reader: .popover))
                } catch {
                    return .failure(error)
                }
            }
            guard !Task.isCancelled else { return }
            self?.land(result, key: key)
        }
    }

    private func land(_ result: Result<EditReceiptTool.Read?, Error>, key: Round) {
        task = nil
        asked = nil
        guard shown?.round == key else { return }
        if case .success(let read?) = result {
            shown?.receipt = read.outcome.receipt
            shown?.after = read.after
            shown?.failed = false
        } else {
            shown?.failed = true
        }
        shown?.reading = false
    }

    private func cancel() {
        task?.cancel()
        task = nil
        asked = nil
        if shown?.reading == true { shown?.reading = false }
    }

    // MARK: Renders

    /// The off-screen renders (scripts/render-project-versions.sh) show a state as it is: nothing is read.
    func show(_ state: Shown) {
        cancel()
        isStaged = true
        shown = state
    }
}
