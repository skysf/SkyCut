import Foundation

// MARK: - One-click «Connect Sky Studio»: the Settings runner
//
// What this owns (CONNECT0 Revision 2 §1, §5, §6.1): one attempt at a time, numbered, started only by the user's click in Settings →
// Sky Studio — no AI tool and no background path starts it: the verifier and this install's proof, connect/start, opening exactly
// that request's address in the default browser (the only window that opens, because the user clicked), the code, polling. The key
// the poll delivers is a candidate: it goes into its own keychain item (SkyStudioConnectCandidate), never the daily key, and is
// confirmed with backoff (2, 4, 8 … 60 s) for as long as SkyCut runs; after 3 tries without an answer, or past its confirm window,
// Settings says "Not sure yet" and the old connection keeps working. A definite answer resolves it: confirmed (now or `repeat`) →
// promoted into the daily key by the account (SkyStudioConnectAccount.promote, generation-checked); any other end → the candidate
// deleted and the matching line. A candidate left from before is resolved at launch, when Settings opens and before a new attempt.
// Cancel and Disconnect turn the candidate's intent to cancel first. Every step checks the attempt is still the current one: a
// superseded attempt's late key is never stored, only cancelled.
// The whole browser wait lives here, never in the account's `checking`: an AI call never waits for the browser.
// Not this file: what it reaches outside itself (SkyStudioConnectServices: the account port, the services, the candidate store),
// HTTP (SkyStudioConnectAPI), the rules (SkyStudioConnectFlow, SkyStudioConnectAnswers), the install proof (SkyStudioConnectInstall),
// the candidate item, the daily key and /me (SkyStudioAccount), the rows (SkyStudioConnectSection).

@MainActor
final class SkyStudioConnect: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// connect/start on its way (or a candidate left from before being resolved first).
        case starting
        /// The browser is open; the code to type there.
        case waiting(Waiting)
        /// The candidate is stored and being confirmed (Cancel turns it to cancel).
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
    /// The line after Disconnect.
    @Published private(set) var note: SkyStudioDisconnectNote?
    /// The daily key's origin, for the Disconnect tooltip (`refreshOrigin`).
    @Published private(set) var keyOrigin: KeychainSecret.StoredOrigin = .none
    @Published private(set) var disconnecting = false { didSet { reportActivity() } }
    /// A candidate whose answer is unknown (3 tries, or past its window): the grey "Not sure yet" line.
    @Published private(set) var notSure = false
    /// A candidate left from before that the keychain would not let SkyCut read silently: the line offers Allow…
    @Published private(set) var candidateNeedsPermission = false
    /// The paste fallback under the Connect row ("Paste a key instead"; opened by itself when Connect is not available).
    @Published var pasteOpen = false

    var services: SkyStudioConnectServices
    private let account: any SkyStudioConnectAccount
    private var counter = 0
    private var attempt: Attempt?
    /// The candidate being resolved (in memory; stored in its item unless the keychain asked first).
    private var pending: SkyStudioConnectCandidate?
    private var pendingStored = false
    /// The account generation the pending candidate's promote expects.
    private var expected = 0
    private var resolver: Task<Void, Never>?
    /// The held candidate whose confirm window is being waited out (one wait per attempt).
    private var expiring: String?
    private var rounds = 0
    private var retryAfter: TimeInterval?

    private struct Attempt {
        let counter: Int
        let requestID: String
        let verifier: String
        let url: URL
        let identity: String
        let expected: Int
    }

    init(account: any SkyStudioConnectAccount, services: SkyStudioConnectServices) {
        self.account = account
        self.services = services
    }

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
        _ = services.open(attempt.url)
    }

    /// Cancel while waiting: the request ends in Sky Studio. While finishing (or while the keychain asks): the candidate's intent turns
    /// to cancel first; a cancel that comes too late (already confirmed) promotes and shows Connected with Disconnect.
    func cancel() {
        switch phase {
        case .waiting:
            guard let attempt else { return }
            counter += 1
            self.attempt = nil
            phase = .idle
            outcome = nil
            Task { await cancelRequest(attempt.requestID, attempt.verifier, candidate: nil) }
        case .finishing, .needsPermission(.saveCandidate):
            guard pending != nil else { return }
            counter += 1
            attempt = nil
            phase = .idle
            outcome = nil
            setIntent(.cancel)
        case .idle, .starting, .needsPermission(.promote):
            return
        }
    }

    /// Allow…: the keychain asked before SkyCut could save the candidate or promote the key; the user's click writes interactively.
    func allowSavingKey() {
        guard case .needsPermission(let permission) = phase, let candidate = pending else { return }
        phase = .finishing   // at once: a second click finds nothing to do
        Task {
            switch permission {
            case .saveCandidate: await store(candidate, access: .interactive)
            case .promote: await promote(candidate, access: .interactive)
            }
        }
    }

    /// Allow… on a candidate left from before that could not be read silently.
    func allowReadingCandidate() {
        guard candidateNeedsPermission else { return }
        candidateNeedsPermission = false
        Task { await adoptLeftover(await services.candidate.read(true)) }
    }

    /// Disconnect: first a candidate (its intent turns to disconnect: a cancel that comes too late revokes that key), then the daily
    /// key: a Connect key revoked in Sky Studio (its own Bearer), then removed here; a pasted or legacy key only removed here.
    func disconnect() {
        guard phase == .idle, !disconnecting else { return }
        disconnecting = true
        note = nil
        outcome = nil
        Task {
            defer { disconnecting = false }
            // The attempt first (§5): its intent turns to disconnect; without an answer it stays and is resolved later.
            if var candidate = pending {
                candidate.intent = .disconnect
                pending = candidate
                resolver?.cancel()
                if await !resolveOnce(candidate) { startResolver() }
            }
            let origin = await services.keyOrigin()
            var revoke: SkyStudioConnectRevoke?
            if origin == .origin(.connect) {
                if case .key(let key) = await services.readKey() { revoke = await services.api.revokeConnectKey(key) }
                else { revoke = .unreachable }
            }
            await accountSettled()
            let removed = await account.removeStoredKey()
            note = SkyStudioDisconnectNote(origin: origin, revoke: revoke, removed: removed)
            if removed == .removed { keyOrigin = .none }
        }
    }

    /// A paste is about to replace the daily key: a pending candidate's attempt ends first, and a key it turns out to have
    /// committed is revoked (the paste replaces it), as for Disconnect.
    func pasteWillReplaceKey() {
        if pending != nil { setIntent(.disconnect) }
    }

    /// The daily key's origin for the Disconnect tooltip; Settings asks when it shows a key.
    func refreshOrigin() async {
        keyOrigin = await services.keyOrigin()
    }

    /// Settings → Sky Studio opened: a candidate whose answer is unknown is asked again now.
    func settingsOpened() {
        guard pending != nil, phase == .idle else { return }
        startResolver()
    }

    // MARK: The launch

    /// After the account's first look at launch: a candidate left in its item is resolved by its intent, in the background, with
    /// silent reads (one the keychain will not give silently waits for Allow…). The daily key works meanwhile.
    func resolveAfterLaunch() async {
        guard pending == nil else { return }
        await adoptLeftover(await services.candidate.read(false))
    }

    private func adoptLeftover(_ read: SkyStudioConnectCandidateItem.Read) async {
        switch read {
        case .candidate(let candidate):
            pending = candidate
            pendingStored = true
            expected = account.keyGeneration
            rounds = 0
            startResolver()
        case .needsPermission:
            notSure = true
            candidateNeedsPermission = true
        case .none, .unavailable:
            return
        }
    }

    // MARK: The attempt

    private func begin(_ current: Int) async {
        if pending == nil, case .candidate(let left) = await services.candidate.read(false) {
            pending = left
            pendingStored = true
            expected = account.keyGeneration
        }
        if let left = pending {
            // A candidate first, by its intent: confirmed → promoted and Connected (no new attempt); ended → deleted and a new
            // attempt; no answer → the offline line and nothing changes.
            resolver?.cancel()
            guard await resolveOnce(left) else {
                notSure = true
                startResolver()
                return end(current, outcome ?? .offline)
            }
            guard current == counter, pending == nil, phase == .starting else { return }
            outcome = nil
        }
        await start(current)
    }

    private func start(_ current: Int) async {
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
        let attempt = Attempt(counter: current, requestID: started.requestID, verifier: secret.verifier, url: url,
                              identity: UUID().uuidString, expected: account.keyGeneration)
        self.attempt = attempt
        phase = .waiting(Waiting(code: SkyStudioConnectFlow.displayCode(started.userCode),
                                 minutes: SkyStudioConnectFlow.minutes(started.expiresIn), offline: false))
        _ = services.open(url)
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

    /// The poll delivered a candidate: into its own item (never the daily key), then confirmed. A superseded attempt's late key is
    /// never stored: cancel discards it in Sky Studio.
    private func picked(_ attempt: Attempt, key: String, confirmWithin: TimeInterval) async {
        guard attempt.counter == counter else { return await cancelRequest(attempt.requestID, attempt.verifier, candidate: key) }
        let candidate = SkyStudioConnectCandidate(
            key: key, requestID: attempt.requestID, codeVerifier: attempt.verifier, attempt: attempt.identity,
            machineHash: services.machineHash, confirmBy: services.now().addingTimeInterval(confirmWithin), intent: .confirm)
        self.attempt = nil
        pending = candidate
        pendingStored = false
        expected = attempt.expected
        rounds = 0
        await store(candidate, access: .silent)
    }

    private func store(_ candidate: SkyStudioConnectCandidate, access: KeychainSecret.Access) async {
        guard pending?.attempt == candidate.attempt else { return }
        phase = .finishing
        let intent = pending?.intent ?? .confirm
        var toWrite = candidate
        toWrite.intent = intent
        switch await services.candidate.write(toWrite, access) {
        case .saved:
            pendingStored = true
            startResolver()
        case .needsPermission:
            guard services.now() < candidate.confirmBy else { return await giveUp(candidate) }
            phase = .needsPermission(.saveCandidate)
            expire(candidate)
        case .failed(let status):
            await cancelRequest(candidate.requestID, candidate.codeVerifier, candidate: candidate.key)
            pending = nil
            end(counter, .keychainRefused(status))
        case .stale:
            await giveUp(candidate)
        }
    }

    /// A candidate held for Allow… is given up when its confirm window ends (Sky Studio discards it then anyway).
    private func expire(_ candidate: SkyStudioConnectCandidate) {
        guard expiring != candidate.attempt else { return }
        expiring = candidate.attempt
        Task {
            await services.pause(max(0, candidate.confirmBy.timeIntervalSince(services.now())))
            expiring = nil
            guard pending?.attempt == candidate.attempt, phase == .needsPermission(.saveCandidate) else { return }
            await giveUp(candidate)
        }
    }

    private func giveUp(_ candidate: SkyStudioConnectCandidate) async {
        await cancelRequest(candidate.requestID, candidate.codeVerifier, candidate: candidate.key)
        pending = nil
        end(counter, .didNotFinish)
    }

    // MARK: Resolving a candidate (confirm, or cancel)

    private func setIntent(_ intent: SkyStudioConnectCandidate.Intent) {
        guard var candidate = pending else { return }
        candidate.intent = intent
        pending = candidate
        rounds = 0
        if phase == .needsPermission(.saveCandidate) { phase = .idle }
        startResolver()
    }

    /// One resolver at a time, for as long as SkyCut runs: confirm or cancel by the intent, again after 2, 4, 8 … 60 s. It holds the
    /// runner only during a round, so a runner nobody holds any more (a check's) stops.
    private func startResolver() {
        resolver?.cancel()
        resolver = Task { [weak self] in
            while !Task.isCancelled {
                guard let runner = self, await runner.resolveRound() else { return }
            }
        }
    }

    /// One round: true to go on (no definite answer yet, after the pause), false when resolved or nothing is pending.
    private func resolveRound() async -> Bool {
        guard let candidate = pending else { return false }
        if await resolveOnce(candidate) { return false }
        rounds += 1
        if rounds >= SkyStudioConnectFlow.notSureAfter || services.now() >= candidate.confirmBy {
            notSure = true
            if phase == .finishing { phase = .idle }
        }
        await services.pause(SkyStudioConnectFlow.backoff(round: rounds - 1, after: retryAfter))
        return pending != nil
    }

    /// One confirm or cancel by the candidate's intent; true when Sky Studio gave a definite answer (acted on), false to ask again.
    private func resolveOnce(_ candidate: SkyStudioConnectCandidate) async -> Bool {
        if candidate.intent != .confirm, pendingStored, candidate != storedCopy {
            _ = await services.candidate.write(candidate, .silent)   // the intent first, then the cancel (§5)
            storedCopy = candidate
        }
        let step: SkyStudioConnectStep
        if candidate.intent == .confirm {
            let answer = await services.api.connectConfirm(key: candidate.key, requestID: candidate.requestID, verifier: candidate.codeVerifier)
            step = .after(confirm: answer, intent: pending?.intent ?? candidate.intent)
        } else {
            let answer = await services.api.connectCancel(requestID: candidate.requestID, verifier: candidate.codeVerifier,
                                                          candidate: candidate.key)
            step = .after(cancel: answer, intent: pending?.intent ?? candidate.intent)
        }
        guard pending?.attempt == candidate.attempt else { return true }
        switch step {
        case .promote:
            await promote(candidate, access: .silent)
        case .revokeAndDelete:
            _ = await services.api.revokeConnectKey(candidate.key)
            await drop(candidate, outcome: nil)
        case .delete(let outcome):
            await drop(candidate, outcome: outcome)
        case .connectionEnded:
            await drop(candidate, outcome: .connectionEnded)
            await account.connectionEnded()
        case .cancelInstead(let line):
            // 426: never dropped on the 426 alone (CXSSFREE1 finding 1): the intent turns to cancel and the cancel's real answer
            // decides (too late → promoted). The update line unless it was promoted, also while the cancel has no answer yet.
            guard var turned = pending else { return true }
            if turned.intent == .confirm { turned.intent = .cancel }
            pending = turned
            let promotedBefore = promotions
            let resolved = await resolveOnce(turned)
            if promotions == promotedBefore {
                outcome = line
                if phase == .finishing { phase = .idle }
            }
            return resolved
        case .askAgain(let after):
            retryAfter = after
            return false
        }
        return true
    }

    private var storedCopy: SkyStudioConnectCandidate?
    /// Promotes so far (the 426 path tells a promote from a delete by it).
    private var promotions = 0

    /// The candidate is promoted into the daily key (generation-checked). A stale promote means the attempt was superseded by a
    /// Disconnect or a paste: that key is revoked and the item deleted. A promote the keychain asks about waits for Allow…; one it
    /// refuses keeps the candidate (it holds the confirmed key) for the next launch.
    private func promote(_ candidate: SkyStudioConnectCandidate, access: KeychainSecret.Access) async {
        guard pending?.attempt == candidate.attempt else { return }
        await accountSettled()
        guard pending?.attempt == candidate.attempt else { return }
        switch await account.promote(candidate.key, expected: expected, access: access) {
        case .promoted:
            promotions += 1
            pending = nil
            storedCopy = nil
            notSure = false
            keyOrigin = .origin(.connect)
            pasteOpen = false
            phase = .idle
            outcome = nil
        case .needsPermission:
            phase = .needsPermission(.promote)
        case .stale:
            _ = await services.api.revokeConnectKey(candidate.key)
            await drop(candidate, outcome: nil)
        case .failed(let status):
            phase = .idle
            outcome = .keychainRefused(status)
        }
    }

    private func drop(_ candidate: SkyStudioConnectCandidate, outcome: SkyStudioConnectOutcome?) async {
        _ = await services.candidate.delete()
        guard pending?.attempt == candidate.attempt else { return }
        pending = nil
        storedCopy = nil
        notSure = false
        if phase == .finishing || phase == .needsPermission(.saveCandidate) || phase == .needsPermission(.promote) { phase = .idle }
        if let outcome { self.outcome = outcome }
    }

    private func showOffline(_ offline: Bool, for attempt: Attempt) {
        guard attempt.counter == counter, case .waiting(var waiting) = phase, waiting.offline != offline else { return }
        waiting.offline = offline
        phase = .waiting(waiting)
    }

    private func end(_ current: Int, _ outcome: SkyStudioConnectOutcome?) {
        guard current == counter else { return }
        attempt = nil
        phase = .idle
        self.outcome = outcome
    }

    /// AI calls see the account through this (SkyStudioAccount.aiReadiness): a Connect or Disconnect in progress is unsettled,
    /// Allow… pending is the user's; the browser wait itself stays here.
    private func reportActivity() {
        let activity: SkyStudioConnectActivity
        switch phase {
        case .needsPermission: activity = .needsPermission
        case .starting, .waiting, .finishing: activity = .connecting
        case .idle: activity = disconnecting ? .connecting : .none
        }
        account.connectActivity(activity)
    }

    /// Before a promote or a delete: other account work in flight ends first (an ask, Allow, the launch's look), waited for here
    /// and never in the account (FREE1 round 5), at most a minute.
    private func accountSettled() async {
        var waited = 0
        while account.isBusy, waited < 120 {
            waited += 1
            await services.pause(0.5)
        }
    }

    /// A cancel whose answer changes nothing here. `candidate`: the candidate key when one was delivered (its own Bearer), else nil.
    private func cancelRequest(_ requestID: String, _ verifier: String, candidate: String?) async {
        await services.api.connectCancel(requestID: requestID, verifier: verifier, candidate: candidate)
    }
}
