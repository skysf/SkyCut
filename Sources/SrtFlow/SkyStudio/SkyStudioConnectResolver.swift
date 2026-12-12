import Foundation

// MARK: - One-click Connect: resolving a candidate, one loop per attempt
//
// What this owns (CONNECT0 Revision 2 §5; Codex on PR #604, round 1 findings 1, 2, 4, 5, round 2 findings 1, 2, 4, 6): a candidate
// from the moment the poll delivers it — stored into its own item (only where none is), confirmed, or cancelled by what the user
// asked last (SkyStudioConnectIntents, read before every request and again on its answer), with backoff (2, 4, 8 … 60 s) for as
// long as SkyCut runs, then promoted into the daily key (only while that still holds what it held when the attempt began) or
// deleted — and a candidate left from before, by one rule at launch, when Settings opens, at Connect and at Disconnect. One loop
// per attempt does every step, network or keychain; everyone else only records what the user asked and wakes it, or waits for the
// result of its next step (`settle`: a step that starts after the call, so it follows what was just asked; a final result ends every
// wait): never a second resolution of the same attempt. A resolved attempt (promoted,
// or ended) is recorded `done` before anything else and leaves this loop at once: a leftover item of it is deleted later, never
// confirmed again. A step that needs the user (the keychain asks before the candidate is stored or the key promoted) stays
// parked, its Allow… on screen, until the user clicks. Only contract answers are definite (SkyStudioConnectMatrix).
// Not this file: the attempt before the candidate and the rows' state (SkyStudioConnect), the daily key and /me (the account),
// HTTP (SkyStudioConnectAPI), the candidate item (SkyStudioConnectCandidate).

@MainActor
final class SkyStudioConnectResolver {
    /// What the runner is told (it owns the rows).
    struct Events {
        /// Promoted: Connected (also from the background).
        var connected: @MainActor () -> Void
        /// Settled without a connection, with this line (nil: none).
        var ended: @MainActor (SkyStudioConnectOutcome?) -> Void
        /// The keychain asks first: Allow… stays on screen until the user clicks.
        var needsPermission: @MainActor (SkyStudioConnect.Permission) -> Void
        /// No answer for 3 tries, or past the confirm window: Not sure yet (it goes on).
        var unsure: @MainActor () -> Void
        /// A line while it goes on (426: the update line until the cancel decides).
        var line: @MainActor (SkyStudioConnectOutcome) -> Void
        /// notSure, Allow… on a leftover, a step in flight or the unconfirmed revoke changed.
        var changed: @MainActor () -> Void
    }

    /// How the attempt stands after the loop's next result.
    enum Settle: Equatable {
        /// Nothing is left: a new attempt may start.
        case clear
        case connected
        /// No definite answer yet (Not sure yet): nothing new starts.
        case unknown
        /// Its item cannot be read now (Not sure yet; Allow… when it needs the user): nothing new starts.
        case unreadable
        case needsPermission(SkyStudioConnect.Permission)
        /// The keychain refused a step (its status): kept for the next launch or Connect.
        case stuck(Int32)
    }

    struct Pending: Equatable {
        let candidate: SkyStudioConnectCandidate
        /// What its item holds (`.absent` until stored): every delete names it.
        var item: KeychainSecret.Content
        /// Sky Studio confirmed it: only the promote is left.
        var confirmed = false
    }

    private enum Turn: Equatable {
        case settled(Settle)
        case unknown
        /// The next step at once (stored).
        case again
    }

    private(set) var pending: Pending?
    private(set) var notSure = false { didSet { if notSure != oldValue { events.changed() } } }
    private(set) var candidateNeedsPermission = false { didSet { if candidateNeedsPermission != oldValue { events.changed() } } }
    /// A step in flight (bounded): AI calls see the account unsettled meanwhile.
    private(set) var resolving = false { didSet { if resolving != oldValue { events.changed() } } }
    /// The candidate held is a resolved attempt's leftover (done): garbage, only its delete is left (Codex on PR #604 round 3,
    /// finding 5: a Connect click may let the keychain ask for it).
    var holdsDone: Bool { pending.map { services.intents.intent(for: $0.candidate.attempt) == .done } ?? false }

    private let account: any SkyStudioConnectAccount
    private let services: SkyStudioConnectServices
    private let events: Events
    private var loop: Task<Void, Never>?
    private var napping: Task<Void, Never>?
    /// Steps begun so far; a wait is answered by a step that begins after it (`after`), or by a final result.
    private var begun = 0
    private var waiters: [(after: Int, continuation: CheckedContinuation<Settle, Never>)] = []
    /// Waiting for the user's Allow….
    private var parked: SkyStudioConnect.Permission?
    /// Allow… clicked: the next store or promote may let the keychain ask.
    private var allowed = false
    private var rounds = 0
    private var retryAfter: TimeInterval?
    private var expiring: String?

    init(account: any SkyStudioConnectAccount, services: SkyStudioConnectServices, events: Events) {
        self.account = account
        self.services = services
        self.events = events
    }

    // MARK: Entry points (each only records, wakes or waits: the loop does the steps)

    /// A candidate the poll just delivered: from now on only this loop touches it (stored first, then confirmed).
    func take(_ candidate: SkyStudioConnectCandidate) {
        pending = Pending(candidate: candidate, item: .absent)
        rounds = 0
        retryAfter = nil
        notSure = false
        parked = nil
        allowed = false
        run()
    }

    /// The leftover rule (Connect, Disconnect): the candidate in memory, else its item read silently; then the result of its
    /// loop's next step (a sleeping loop is woken; a step already on its way is waited out first), never a second loop. No answer
    /// now says Not sure yet. `allowing`: a Connect click's interaction for that step (a resolved attempt's leftover: finding 5).
    func settle(allowing: Bool = false) async -> Settle {
        if pending == nil {
            switch adopt(await services.candidate.read(false)) {
            case .none: return .clear
            case .unreadable: return .unreadable
            case .found: break
            }
        }
        if let parked { return .needsPermission(parked) }
        guard pending != nil else { return .clear }
        if allowing { allowed = true }
        run()
        wake()
        let after = begun
        let settle = await withCheckedContinuation { waiters.append((after, $0)) }
        if allowing { allowed = false }   // never left for a background step
        if settle == .unknown { notSure = true }
        return settle
    }

    /// Launch and Settings opening: the same, without waiting for a result.
    func resume() async {
        if pending == nil, adopt(await services.candidate.read(false)) != .found { return }
        if parked == nil { run() }
    }

    /// The user asked something new of the attempt (Cancel, Disconnect, a paste: recorded first by the caller): acted on now.
    func kick() {
        guard pending != nil else { return }
        if parked == .saveCandidate { parked = nil }   // a candidate held for Allow…: Cancel ends it instead
        guard parked == nil else { return }
        rounds = 0
        run()
        wake()
    }

    /// Allow… for a parked step: done next, and this time the keychain may ask (the user clicked).
    func allow() {
        guard parked != nil else { return }
        parked = nil
        allowed = true
        run()
    }

    /// Allow… for a leftover item the keychain would not read silently.
    func allowReading() async {
        guard candidateNeedsPermission, pending == nil else { return }
        candidateNeedsPermission = false
        if adopt(await services.candidate.read(true)) == .found { run() }
    }

    // MARK: The loop

    private enum Found { case found, none, unreadable }

    /// The item read: a candidate is taken up; none clears every record (nothing left to protect); unreadable says Not sure yet
    /// (Allow… when it needs the user). Only while nothing is pending (a delivered candidate is this loop's from the start).
    private func adopt(_ read: SkyStudioConnectCandidateItem.Read) -> Found {
        guard pending == nil else { return .found }
        switch read {
        case .candidate(let candidate, let item):
            pending = Pending(candidate: candidate, item: item)
            rounds = 0
            retryAfter = nil
            parked = nil
            allowed = false
            candidateNeedsPermission = false
            return .found
        case .none:
            services.intents.clearAll()
            candidateNeedsPermission = false
            notSure = false
            return .none
        case .needsPermission:
            notSure = true
            candidateNeedsPermission = true
            return .unreadable
        case .unavailable:
            notSure = true
            return .unreadable
        }
    }

    /// One loop for the attempt, for as long as SkyCut runs; it holds the resolver only during a step, so one nobody holds any more
    /// (a check's) stops.
    private func run() {
        guard loop == nil, pending != nil else { return }
        loop = Task { [weak self] in
            while let resolver = self, await resolver.turn() {}
        }
    }

    private func turn() async -> Bool {
        guard let current = pending, parked == nil else { return stop(pending == nil ? .clear : .needsPermission(parked!)) }
        begun += 1
        let index = begun
        resolving = true
        let result = await step(current)
        resolving = false
        switch result {
        case .again:
            return true
        case .settled(let settle):
            return stop(settle)
        case .unknown:
            deliver(.unknown, through: index)
            rounds += 1
            if rounds >= SkyStudioConnectFlow.notSureAfter || services.now() >= current.candidate.confirmBy {
                notSure = true
                events.unsure()
            }
            // Someone still waits for a step of their own (they asked during this one): it goes at once, else after the backoff.
            if waiters.isEmpty { await nap(SkyStudioConnectFlow.backoff(round: rounds - 1, after: retryAfter)) }
            return pending != nil ? true : stop(.clear)
        }
    }

    private func stop(_ settle: Settle) -> Bool {
        loop = nil
        deliver(settle, through: nil)
        return false
    }

    /// Answers the waits a step that began as `index` answers (every wait for a final result: nil).
    private func deliver(_ settle: Settle, through index: Int?) {
        let answered = waiters.filter { index == nil || $0.after < index! }
        waiters.removeAll { index == nil || $0.after < index! }
        for waiter in answered { waiter.continuation.resume(returning: settle) }
    }

    private func nap(_ seconds: TimeInterval) async {
        let pause = services.pause
        let sleep = Task { await pause(seconds) }
        napping = sleep
        await sleep.value
        napping = nil
    }

    private func wake() { napping?.cancel() }

    /// One step, by what is left and what the user asked last.
    private func step(_ current: Pending) async -> Turn {
        let attempt = current.candidate.attempt
        let intent = services.intents.intent(for: attempt)
        if intent == .done { return await collect(current) }
        if current.confirmed { return intent == .disconnect ? await revokeAndDrop(current) : await promote(current) }
        if current.item == .absent, intent == .confirm { return await store(current) }
        let decided: SkyStudioConnectStep
        if intent == .confirm {
            let answer = await services.api.connectConfirm(key: current.candidate.key, requestID: current.candidate.requestID,
                                                           verifier: current.candidate.codeVerifier)
            decided = .after(confirm: answer, intent: services.intents.intent(for: attempt))   // the user's latest action wins
        } else {
            let answer = await services.api.connectCancel(requestID: current.candidate.requestID,
                                                          verifier: current.candidate.codeVerifier, candidate: current.candidate.key)
            decided = .after(cancel: answer, intent: services.intents.intent(for: attempt))
        }
        switch decided {
        case .promote:
            pending?.confirmed = true
            return await promote(Pending(candidate: current.candidate, item: current.item, confirmed: true))
        case .revokeAndDelete:
            return await revokeAndDrop(current)
        case .delete(let outcome):
            return await drop(current, outcome: outcome)
        case .connectionEnded:
            let turn = await drop(current, outcome: .connectionEnded)
            await account.connectionEnded()
            return turn
        case .cancelInstead(let line):
            // 426: never dropped on the 426 alone (CXSSFREE1 finding 1): cancel is recorded and asked in this same step, and its
            // real answer decides (too late → promoted); the update line unless it was promoted, also while it has no answer.
            services.intents.record(attempt, .cancel)
            let turn = await step(current)
            if turn != .settled(.connected) { events.line(line) }
            return turn
        case .askAgain(let after):
            retryAfter = after
            return .unknown
        }
    }

    /// Into its own item, only where none is (silently; after Allow…, letting the keychain ask).
    private func store(_ current: Pending) async -> Turn {
        guard services.now() < current.candidate.confirmBy else { return await giveUp(current, outcome: .didNotFinish) }
        let access: KeychainSecret.Access = allowed ? .interactive : .silent
        allowed = false
        switch await services.candidate.store(current.candidate, access) {
        case .saved:
            pending?.item = current.candidate.itemContent
            return .again
        case .needsPermission:
            park(.saveCandidate)
            expire(current)
            return .settled(.needsPermission(.saveCandidate))
        case .stale:
            // Another item is there (a candidate SkyCut did not know of): never stored over it; this one is discarded.
            return await giveUp(current, outcome: .didNotFinish)
        case .failed(let status):
            return await giveUp(current, outcome: .keychainRefused(status))
        }
    }

    /// Into the daily key, only while it still holds what it held when the attempt began (the account's one keychain job).
    private func promote(_ current: Pending) async -> Turn {
        await SkyStudioConnectDisconnect.settled(account, pause: services.pause)
        let access: KeychainSecret.Access = allowed ? .interactive : .silent
        allowed = false
        let attempt = current.candidate.attempt
        switch await account.promote(current.candidate, item: current.item, access: access) {
        case .promoted(let candidateLeft):
            // Done first (sticky), and out of this loop before anything else: nothing can confirm it again.
            services.intents.record(attempt, .done)
            services.intents.setRevokeUnconfirmed(false)   // this commit revoked this install's older Connect keys too
            pending = nil
            notSure = false
            if !candidateLeft { services.intents.clear(attempt) }
            events.connected()
            return .settled(.connected)
        case .needsPermission:
            park(.promote)
            return .settled(.needsPermission(.promote))
        case .stale:
            // The daily key changed since the attempt began (a paste or a Disconnect): never promoted; its key revoked, dropped.
            return await revokeAndDrop(current)
        case .failed(let status):
            events.line(.keychainRefused(status))   // kept: it holds the confirmed key (the next launch, or Connect, tries again)
            return .settled(.stuck(status))
        }
    }

    private func revokeAndDrop(_ current: Pending) async -> Turn {
        _ = await SkyStudioConnectDisconnect.revokeCommitted(current.candidate.key, services: services)
        events.changed()
        return await drop(current, outcome: nil)
    }

    /// Resolved without a connection: recorded `done` first (a leftover item of it is garbage from now on), then its item deleted
    /// while it still holds what this loop read or wrote.
    private func drop(_ current: Pending, outcome: SkyStudioConnectOutcome?) async -> Turn {
        let attempt = current.candidate.attempt
        services.intents.record(attempt, .done)
        events.ended(outcome)
        return await collect(current)
    }

    /// A resolved attempt's item: deleted (never confirmed); refused, it stays (done) for the next launch or Connect, whose click
    /// lets the keychain ask (`settle(allowing:)`).
    private func collect(_ current: Pending) async -> Turn {
        let access: KeychainSecret.Access = allowed ? .interactive : .silent
        allowed = false
        switch await services.candidate.delete(current.item, access) {
        case .removed, .stale:
            services.intents.clear(current.candidate.attempt)
            pending = nil
            notSure = false
            return .settled(.clear)
        case .failed(let status):
            return .settled(.stuck(status))
        }
    }

    /// A candidate that was never stored is discarded in Sky Studio (its own Bearer): nothing to delete here.
    private func giveUp(_ current: Pending, outcome: SkyStudioConnectOutcome) async -> Turn {
        await services.api.connectCancel(requestID: current.candidate.requestID, verifier: current.candidate.codeVerifier,
                                         candidate: current.candidate.key)
        services.intents.clear(current.candidate.attempt)
        pending = nil
        notSure = false
        events.ended(outcome)
        return .settled(.clear)
    }

    private func park(_ permission: SkyStudioConnect.Permission) {
        parked = permission
        events.needsPermission(permission)
    }

    /// A candidate held for Allow… is given up when its confirm window ends (Sky Studio discards it then anyway): the loop does it.
    private func expire(_ current: Pending) {
        guard expiring != current.candidate.attempt else { return }
        expiring = current.candidate.attempt
        let wait = max(0, current.candidate.confirmBy.timeIntervalSince(services.now()))
        let pause = services.pause
        Task { [weak self] in
            await pause(wait)
            guard let self else { return }
            self.expiring = nil
            guard self.pending?.candidate.attempt == current.candidate.attempt, self.parked == .saveCandidate else { return }
            self.parked = nil
            self.run()
        }
    }
}
