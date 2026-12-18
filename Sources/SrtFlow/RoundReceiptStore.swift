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
// popover says so quietly and the last receipt stays until the new one replaces it. A read lands only as a read of this
// round, of the document open now (a round's own generation: another file opened into the window keeps the round) and of the
// timeline as it is now; anything else is dropped and, with the popover open, read again. Reads run only while the popover
// is open: one still running when it closes is cancelled (only the transcription it started stops; words it already wrote
// stay), so it never holds the one transcription slot the person's Generate and the AI's transcriptions share while nobody
// looks (Codex CXRCPT5), and the next open reads again. "Fix these" applies the fixes of the list the popover shows
// (EditFixApply.fromBanner with its revision, bound at the click), keeps what it ended with until the popover closes, and
// reads again after fixes landed or a stale list.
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

    /// The project closed.
    static func forget(_ project: VideoEditProject) {
        stores[project.shortID]?.cancel()
        stores[project.shortID] = nil
    }

    /// Whether the round has a receipt to show: it finished (or was stopped) after changing the project, its starting point was
    /// saved as a version to read since, and it began on the document open now (another file opened into the window keeps
    /// the short id and the round, whose version id would be looked up in the new document's folder: Codex CXRCPT5 finding 6),
    /// with its versions still in the folder that version was saved in (`AIRound.startingVersion`, Codex CXRCPT9 finding 2).
    static func showsReceipt(_ round: AIRound, in project: VideoEditProject) -> Bool {
        (round.phase == .finished || round.phase == .stopped) && round.changeCount > 0 && round.startingVersion(of: project) != nil
    }

    // MARK: The popover

    /// The popover opened (or the round finished while it was open).
    func open(_ project: VideoEditProject) {
        isOpen = true
        refresh(project)
    }

    /// The popover closed: a read still running stops (its transcription with it), and the next open reads again.
    func close() {
        isOpen = false
        cancel()
        if shown?.fixed != nil { shown?.fixed = nil }
    }

    /// "Fix these": the fixes of the list the popover shows (bound at the click: a newer read replacing it makes it stale), then
    /// a read again when the project changed or the list was stale.
    func fix(_ project: VideoEditProject) {
        guard let current = shown, !current.fixing, let revision = current.receipt?.fixes?.revision else { return }
        shown?.fixing = true
        shown?.fixed = nil
        Task { [weak self, weak project] in
            guard let project else { return }
            let outcome = await EditFixApply.fromBanner(project, revision: revision)
            guard let self, self.shown?.round == current.round else { return }
            self.shown?.fixing = false
            self.shown?.fixed = outcome
            switch outcome {
            case .applied, .refused(.staleRevision, _, _):
                self.shown?.after = nil   // read again even with the timeline as it was: a newer read may hold the list
                self.refresh(project)
            case .refused: break
            }
        }
    }

    // MARK: Reading

    private func refresh(_ project: VideoEditProject) {
        guard isOpen, !isStaged, let round = AISession.shared.existingRound(for: project), Self.showsReceipt(round, in: project)
        else { return }
        let key = Round(id: round.id, generation: project.documentGeneration)
        if shown?.round != key {
            cancel()
            shown = Shown(round: key)
        }
        if task != nil, asked == project.state { return }   // a read of the project as it is now is on its way
        if task == nil, shown?.failed == false, let after = shown?.after, after == project.state { return }
        start(project, key: key)
    }

    private func start(_ project: VideoEditProject, key: Round) {
        task?.cancel()
        asked = project.state
        shown?.reading = true
        task = Task { [weak self, weak project] in
            guard let project else { return }
            let result: Result<EditReceiptTool.Read?, Error> = await AIToolRouter.shared.onProjectLine(project, tool: "round_receipt") {
                do {
                    try Task.checkCancellation()   // cancelled while it waited its turn: nothing frozen, nothing read
                    // The starting version as the round names it now, looked up in the same turn: a Save As while this waited
                    // saved it again in the new folder, where the id named before may be another version (Codex CXRCPT7).
                    guard let round = AISession.shared.existingRound(for: project), round.id == key.id,
                          let version = round.startingVersion(of: project) else { return .success(nil) }   // dropped where it lands
                    return .success(try await EditReceiptTool.read(project, since: version, reader: .popover))
                } catch {
                    return .failure(error)
                }
            }
            guard !Task.isCancelled else { return }
            self?.land(result, key: key, project: project)
        }
    }

    /// Shown only as a read of this round, of the document open now and of the timeline as it is now; anything else is
    /// dropped, never shown as current, and read again while the popover is open (Codex CXRCPT5 finding 6).
    private func land(_ result: Result<EditReceiptTool.Read?, Error>, key: Round, project: VideoEditProject) {
        task = nil
        asked = nil
        guard shown?.round == key else { return }
        shown?.reading = false
        guard project.documentGeneration == key.generation, let round = AISession.shared.existingRound(for: project),
              round.id == key.id, Self.showsReceipt(round, in: project) else { return }
        switch result {
        case .success(let read?) where read.after == project.state:
            shown?.receipt = read.outcome.receipt
            shown?.after = read.after
            shown?.failed = false
        case .success(.some):   // the timeline changed while it read: read it as it is now
            refresh(project)
        case .success(nil), .failure:
            shown?.failed = true
        }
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
