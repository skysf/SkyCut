import Foundation
import Security

// MARK: - One-click «Connect Sky Studio»: the Settings runner
//
// What this owns (CONNECT0 Revision 2 §1, §5, §6.1): one attempt at a time, numbered, started only by the user's click in Settings →
// Sky Studio — no AI tool and no background path starts it: what the daily key holds at its start (the promote's precondition), the
// verifier and this install's proof, connect/start, opening exactly that request's address in the default browser (the only window
// that opens, because the user clicked), the code, polling. The key the poll delivers is a candidate and goes to the resolver
// (SkyStudioConnectResolver: one loop per attempt stores, confirms, promotes or deletes it, and resolves a candidate left from
// before). The clicks record what the user asked before anything acts on it (SkyStudioConnectIntents: Cancel while finishing,
// Disconnect, and a paste once it wrote — for the attempt known and for whatever candidate is left — in one order) and wake the
// loop or wait for its next result; they never resolve a candidate themselves. Then the rows' state: the phase, the attempt's
// line, the note after Disconnect, the unconfirmed revoke's own line (Codex on PR #604 round 2, note 1). A superseded attempt's
// late key is never stored, only cancelled. The whole browser wait lives here, never in the account's `checking`: an AI call never waits for the browser.
// Not this file: the candidate's resolution (SkyStudioConnectResolver), what it reaches outside itself (SkyStudioConnectServices),
// HTTP (SkyStudioConnectAPI), the rules (SkyStudioConnectFlow, SkyStudioConnectMatrix, SkyStudioConnectAnswers), Disconnect's
// daily-key half (SkyStudioConnectDisconnect), the daily key and /me (SkyStudioAccount), the rows (SkyStudioConnectSection).

@MainActor
final class SkyStudioConnect: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// connect/start on its way (or a candidate left from before being resolved first).
        case starting
        /// The browser is open; the code to type there.
        case waiting(Waiting)
        /// The candidate is being stored and confirmed (Cancel turns it to cancel).
        case finishing
        /// The keychain asks before SkyCut can save the candidate or promote the key: Allow…
        case needsPermission(Permission)
    }

    enum Permission: Equatable { case saveCandidate, promote }

    struct Waiting: Equatable {
        /// As shown: `048 213`.
        var code: String
        var minutes: Int
        /// 3 polls in a row got no answer (it keeps trying).
        var offline: Bool
    }

    @Published private(set) var phase: Phase = .idle { didSet { reportActivity() } }
    /// Why the last attempt ended without a connection.
    @Published private(set) var outcome: SkyStudioConnectOutcome?
    /// The line after Disconnect about this Mac's key.
    @Published private(set) var note: SkyStudioDisconnectNote?
    /// A revoke Sky Studio did not confirm (kept until a later connection revokes that key): its own line, beside any note.
    @Published private(set) var revokeUnconfirmed = false
    /// The daily key's origin, for the Disconnect tooltip (`refreshOrigin`).
    @Published private(set) var keyOrigin: KeychainSecret.StoredOrigin = .none
    @Published private(set) var disconnecting = false { didSet { reportActivity() } }
    /// The paste fallback under the Connect row ("Paste a key instead"; opened by itself when Connect is not available).
    @Published var pasteOpen = false

    var services: SkyStudioConnectServices
    private let account: any SkyStudioConnectAccount
    private var counter = 0
    private var attempt: Attempt?
    private(set) lazy var resolver = SkyStudioConnectResolver(account: account, services: services, events: resolverEvents())

    private struct Attempt {
        let counter: Int
        let identity: String
        let dailyBefore: String
        let requestID: String
        let verifier: String
        let url: URL
        let userCode: String
    }

    init(account: any SkyStudioConnectAccount, services: SkyStudioConnectServices) {
        self.account = account
        self.services = services
    }

    /// A candidate whose answer is unknown (3 tries, or past its window): the grey "Not sure yet" line.
    var notSure: Bool { resolver.notSure }
    /// A candidate left from before that the keychain would not let SkyCut read silently: the line offers Allow…
    var candidateNeedsPermission: Bool { resolver.candidateNeedsPermission }

    // MARK: The user's clicks (Settings → Sky Studio only)

    /// Connect Sky Studio…: a candidate left from before is resolved first (confirmed → connected, no new attempt).
    func connect() {
        guard phase == .idle, !disconnecting else { return }
        counter += 1
        let current = counter
        outcome = nil
        note = nil
        phase = .starting
        Task { await begin(current) }
    }

    /// Open the Browser Again: the same request's address, nothing else.
    func openBrowserAgain() {
        guard case .waiting = phase, let attempt else { return }
        _ = services.open(attempt.url, attempt.userCode)
    }

    /// Cancel while waiting: the request ends in Sky Studio. While finishing (or while the keychain asks to save the candidate):
    /// cancel is recorded first, then the loop asks it; a cancel that comes too late (confirmed) promotes and shows Connected.
    func cancel() {
        switch phase {
        case .waiting:
            guard let attempt else { return }
            counter += 1
            self.attempt = nil
            phase = .idle
            outcome = nil
            services.intents.clear(attempt.identity)
            Task { await cancelRequest(attempt.requestID, attempt.verifier, candidate: nil) }
        case .finishing, .needsPermission(.saveCandidate):
            guard let pending = resolver.pending else { return }
            counter += 1
            attempt = nil
            phase = .idle
            outcome = nil
            services.intents.record(pending.candidate.attempt, .cancel)
            resolver.kick()
        case .idle, .starting, .needsPermission(.promote):
            return
        }
    }

    /// Allow…: the keychain asked before SkyCut could save the candidate or promote the key; the loop does it, letting it ask.
    func allowSavingKey() {
        guard case .needsPermission = phase, resolver.pending != nil else { return }
        phase = .finishing   // at once: a second click finds nothing to do
        resolver.allow()
    }

    /// Allow… on a candidate left from before that could not be read silently.
    func allowReadingCandidate() {
        guard candidateNeedsPermission else { return }
        Task { await resolver.allowReading() }
    }

    /// Disconnect: what the user asked is recorded first (for the candidate pending, and for whatever is left), the leftover's loop
    /// gives its next result (a cancel that comes too late revokes that key), then the daily key: a Connect key revoked in Sky
    /// Studio (its own Bearer), then removed here; a pasted or legacy key only removed here.
    func disconnect() {
        guard phase == .idle, !disconnecting else { return }
        disconnecting = true
        note = nil
        outcome = nil
        recordDisconnect()
        Task {
            defer { disconnecting = false }
            _ = await resolver.settle()
            let result = await SkyStudioConnectDisconnect(account: account, services: services).run()
            if result.revokeUnconfirmed { services.intents.setRevokeUnconfirmed(true) }
            refreshRevokeLine()
            note = result.note
            if result.removed { keyOrigin = .none }
        }
    }

    /// A paste replaced the daily key (Settings' Save Key, once the keychain stored it: a paste refused, cancelled or invalid
    /// records nothing — Codex on PR #604 round 3, finding 1): recorded as for Disconnect, whether or not a candidate is known
    /// (read, unread, in flight or unreadable), so a candidate that turns out committed is revoked, never promoted over the paste
    /// (its promote would be stale anyway). An attempt still starting is given up at once (finding 2): it has no request whose key
    /// could come yet, and a start reply that comes later is cancelled — the latest action wins.
    func pasteReplacedKey() {
        if phase == .starting {
            counter += 1
            phase = .idle
        }
        recordDisconnect()
        resolver.kick()
    }

    private func recordDisconnect() {
        if let pending = resolver.pending { services.intents.record(pending.candidate.attempt, .disconnect) }
        services.intents.record(SkyStudioConnectIntents.anyAttempt, .disconnect)
    }

    /// The daily key's origin for the Disconnect tooltip; Settings asks when it shows a key.
    func refreshOrigin() async {
        keyOrigin = await services.keyOrigin()
    }

    /// Settings → Sky Studio opened: the leftover's loop goes on (never a second one) and a candidate left in its item is read again;
    /// a revoke Sky Studio did not confirm is said again.
    func settingsOpened() {
        refreshRevokeLine()
        guard phase == .idle, !disconnecting else { return }
        Task { await resolver.resume() }
    }

    /// After the account's first look at launch: a candidate left in its item is resolved in the background (silent reads; one the
    /// keychain will not give silently waits for Allow…).
    func resolveAfterLaunch() async {
        await resolver.resume()
    }

    // MARK: The attempt

    private func begin(_ current: Int) async {
        // A candidate left over first, joining its loop: confirmed → promoted and Connected (no new attempt); ended → deleted and a
        // new attempt; no answer, an item that can't be read, or a step waiting for Allow… → nothing new starts. A resolved
        // attempt's leftover the keychain would not delete silently: this click lets it ask (Codex on PR #604 round 3, finding 5).
        var settled = await resolver.settle()
        if case .stuck = settled, resolver.holdsDone { settled = await resolver.settle(allowing: true) }
        switch settled {
        case .clear: break
        case .connected: return
        case .unknown: return end(current, .offline)
        case .unreadable: return end(current, nil)
        case .needsPermission: return   // its Allow… stays on screen (Codex on PR #604 round 2, finding 6)
        case .stuck(let status): return end(current, resolver.holdsDone ? .removeRefused(status) : .keychainRefused(status))
        }
        guard current == counter, phase == .starting else { return }
        // An older Disconnect's key the keychain would not delete goes first (silent, then from this click), so the daily item
        // recorded below can never be made stale by that delete later (finding 4).
        var dead = await account.removeDeadKey(.silent)
        if dead == .failed(errSecInteractionNotAllowed) { dead = await account.removeDeadKey(.interactive) }
        switch dead {
        case .removed: break
        case .stale: return end(current, .didNotFinish)
        case .failed(let status): return end(current, .removeRefused(status))
        }
        guard current == counter, phase == .starting else { return }
        outcome = nil
        // What the daily key holds now: a promote later is allowed only while it still holds exactly that.
        var daily = await services.dailyContent(.silent)
        if daily == .needsPermission { daily = await services.dailyContent(.interactive) }   // the user clicked
        let dailyBefore: String
        switch daily {
        case .content(let content):
            guard let recorded = SkyStudioConnectCandidate.dailyBefore(content) else { return end(current, .didNotFinish) }
            dailyBefore = recorded
        case .needsPermission: return end(current, .keychainRefused(errSecAuthFailed))
        case .failed(let status): return end(current, .keychainRefused(status))
        }
        guard current == counter else { return }
        await start(current, identity: UUID().uuidString, dailyBefore: dailyBefore)
    }

    private func start(_ current: Int, identity: String, dailyBefore: String) async {
        guard let secret = SkyStudioConnectSecret.make() else { return end(current, .didNotFinish) }
        let proof: String
        switch await services.installProof() {
        case .proof(let value): proof = value
        case .refused(let status): return end(current, .keychainRefused(status))
        case .slow: return end(current, .didNotFinish)
        }
        guard current == counter else { return }
        let started: SkyStudioConnectStart
        do {
            started = try await services.api.connectStart(challenge: secret.challenge, installProof: proof,
                                                          deviceName: services.deviceName(), app: services.app)
        } catch {
            let outcome = SkyStudioConnectFlow.startOutcome(error)
            if outcome == .unavailable, current == counter { pasteOpen = true }
            return end(current, outcome)
        }
        guard current == counter else { return await cancelRequest(started.requestID, secret.verifier, candidate: nil) }
        guard let url = SkyStudioConnectFlow.verificationURL(started.verificationURL, requestID: started.requestID, base: services.api.base)
        else {
            await cancelRequest(started.requestID, secret.verifier, candidate: nil)
            return end(current, .didNotFinish)
        }
        let attempt = Attempt(counter: current, identity: identity, dailyBefore: dailyBefore, requestID: started.requestID,
                              verifier: secret.verifier, url: url, userCode: started.userCode)
        self.attempt = attempt
        services.intents.record(identity, .began)   // what the user asks of "whatever is left" from now on applies to it
        phase = .waiting(Waiting(code: SkyStudioConnectFlow.displayCode(started.userCode),
                                 minutes: SkyStudioConnectFlow.minutes(started.expiresIn), offline: false))
        _ = services.open(url, started.userCode)
        await poll(attempt, SkyStudioConnectWait(started: services.now(), expiresIn: started.expiresIn, interval: started.interval))
    }

    private func poll(_ attempt: Attempt, _ start: SkyStudioConnectWait) async {
        var wait = start
        var hold: TimeInterval?
        while attempt.counter == counter {
            await services.pause(max(wait.interval, hold ?? 0))
            hold = nil
            guard attempt.counter == counter else { return }
            let last = wait.givesUp(at: services.now())
            let answer = await services.api.connectPoll(requestID: attempt.requestID, verifier: attempt.verifier)
            if case .approved(let key, let within) = answer { return await picked(attempt, key: key, confirmWithin: within) }
            guard attempt.counter == counter else { return }
            switch answer {
            case .approved: return
            case .pending(let interval, let expiresIn): wait.pending(interval: interval, expiresIn: expiresIn, now: services.now())
            case .slowDown(let interval): wait.slowDown(interval)
            case .wait(let seconds): hold = seconds
            case .unreachable: wait.failed()
            case .ended(let outcome, let cancel):
                if cancel { await cancelRequest(attempt.requestID, attempt.verifier, candidate: nil) }
                return end(attempt.counter, outcome)
            }
            showOffline(wait.offline, for: attempt)
            if last {
                await cancelRequest(attempt.requestID, attempt.verifier, candidate: nil)
                return end(attempt.counter, wait.failuresInARow > 0 ? .offline : .expired)
            }
        }
    }

    /// The poll delivered a candidate: the resolver's from now on (stored into its own item, never the daily key, then confirmed).
    /// A superseded attempt's late key is never stored: cancel discards it in Sky Studio.
    private func picked(_ attempt: Attempt, key: String, confirmWithin: TimeInterval) async {
        guard attempt.counter == counter else { return await cancelRequest(attempt.requestID, attempt.verifier, candidate: key) }
        let candidate = SkyStudioConnectCandidate(
            key: key, requestID: attempt.requestID, codeVerifier: attempt.verifier, attempt: attempt.identity,
            machineHash: services.machineHash, confirmBy: services.now().addingTimeInterval(confirmWithin),
            dailyBefore: attempt.dailyBefore)
        self.attempt = nil
        phase = .finishing
        resolver.take(candidate)
    }

    // MARK: What the resolver says

    private func resolverEvents() -> SkyStudioConnectResolver.Events {
        SkyStudioConnectResolver.Events(
            connected: { [weak self] in
                guard let self else { return }
                keyOrigin = .origin(.connect)
                pasteOpen = false
                phase = .idle
                outcome = nil
                refreshRevokeLine()
            },
            ended: { [weak self] outcome in
                guard let self else { return }
                if phase == .finishing || phase == .needsPermission(.saveCandidate) || phase == .needsPermission(.promote) { phase = .idle }
                if let outcome { self.outcome = outcome }
            },
            needsPermission: { [weak self] permission in self?.phase = .needsPermission(permission) },
            unsure: { [weak self] in
                guard let self, phase == .finishing else { return }
                phase = .idle
            },
            line: { [weak self] line in
                guard let self else { return }
                outcome = line
                if phase == .finishing { phase = .idle }
            },
            changed: { [weak self] in
                guard let self else { return }
                objectWillChange.send()
                refreshRevokeLine()
                reportActivity()
            })
    }

    private func refreshRevokeLine() {
        let unconfirmed = services.intents.revokeUnconfirmed()
        if revokeUnconfirmed != unconfirmed { revokeUnconfirmed = unconfirmed }
    }

    private func showOffline(_ offline: Bool, for attempt: Attempt) {
        guard attempt.counter == counter, case .waiting(var waiting) = phase, waiting.offline != offline else { return }
        waiting.offline = offline
        phase = .waiting(waiting)
    }

    private func end(_ current: Int, _ outcome: SkyStudioConnectOutcome?) {
        guard current == counter else { return }
        if let attempt { services.intents.clear(attempt.identity) }
        attempt = nil
        phase = .idle
        self.outcome = outcome
    }

    /// AI calls see the account through this (SkyStudioAccount.aiReadiness): a Connect or Disconnect in progress, or a step of the
    /// resolver in flight, is unsettled; Allow… pending is the user's; the browser wait itself stays here.
    private func reportActivity() {
        account.connectActivity(.of(phase: phase, resolving: resolver.resolving, disconnecting: disconnecting))
    }

    /// A cancel whose answer changes nothing here. `candidate`: the candidate key when one was delivered (its own Bearer), else nil.
    private func cancelRequest(_ requestID: String, _ verifier: String, candidate: String?) async {
        await services.api.connectCancel(requestID: requestID, verifier: verifier, candidate: candidate)
    }
}
