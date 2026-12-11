import AppKit
import Foundation
import SystemConfiguration

// MARK: - One-click «Connect Sky Studio»: the Settings runner
//
// What this owns (CONNECT0 Revision 1 §1, §5, §6.1; Codex findings F5, F13): one attempt at a time, numbered (`generation`), and
// started only by the user's click in Settings → Sky Studio — no AI tool and no background path starts it. The attempt: the
// verifier and this install's credential, connect/start, opening exactly that request's address in the default browser (the only
// window that opens, because the user clicked), the code to type, polling (slow_down; a quiet "no connection" line after 3 polls
// without an answer; the server's latest deadline + the pickup grace, then one last poll and cancel), then the key: stored with
// its origin and confirmed as one account operation, adopted with its first /me (SkyStudioConnectAccount). Every step checks that
// the attempt is still the current one, so a superseded attempt's late key is never stored, only cancelled (which revokes it).
// Also Cancel, Open the Browser Again, Allow… (the keychain asks before the key can be saved: the key waits in memory, at most
// until its confirm window ends), Disconnect (a Connect key revoked in Sky Studio first, then removed here; a pasted one only
// removed here) and the launch's confirm of a key stored but never confirmed (SkyCut quit in between).
// The whole browser wait lives here, never in the account's `checking`: an AI call never waits for the browser.
// Not this file: HTTP (SkyStudioConnectAPI), the rules (SkyStudioConnectFlow), the install credential (SkyStudioConnectInstall),
// the keychain item and /me (SkyStudioAccount), the rows (SkyStudioConnectSection, where the App's `shared` is made).

/// What the runner needs from the account: SkyStudioAccount in the App, a fake in checks and renders.
@MainActor
protocol SkyStudioConnectAccount: AnyObject {
    /// One account operation (an AI call that needs the account waits for it): the key and its origin in one keychain write
    /// (`access`), then `confirm`; once confirmed the key is adopted under a new key generation and /me asked. A key that is not
    /// confirmed does not stay. Waits for the account to be idle (bounded) instead of returning early.
    func installConnectedKey(_ key: String, access: KeychainSecret.Access,
                             confirm: @escaping @MainActor () async -> SkyStudioConnectConfirm) async -> SkyStudioConnectInstalled
    /// Removes the stored key from this Mac (Disconnect, a dead key found at launch): nil when it is gone, else the keychain's status.
    func removeStoredKey() async -> Int32?
}

/// Everything the runner reaches outside itself; checks and renders pass fakes (a fake Sky Studio, no keychain, no browser).
struct SkyStudioConnectServices {
    var api: SkyStudioAPI
    var installProof: () async -> SkyStudioConnectInstall.Answer
    var deviceName: () -> String
    var app: String
    var open: @MainActor (URL) -> Bool
    var pause: (TimeInterval) async -> Void
    var now: () -> Date
    /// The stored key's origin (attributes only: no secret, no dialog).
    var keyOrigin: () async -> KeychainSecret.Origin?
    /// The stored key for Disconnect's revoke: the user clicked, so the keychain may ask.
    var readKey: () async -> KeychainSecret.ReadResult
    /// Where the confirmed mark lives (`SkyStudioConnect.confirmedKey`).
    var marks: UserDefaults

    @MainActor static func production() -> SkyStudioConnectServices {
        SkyStudioConnectServices(
            // No URL cache: a key or a verifier never lands in a disk cache (every answer is no-store anyway).
            api: SkyStudioAPI(session: SkyStudioAPI.uncachedSession),
            installProof: { await SkyStudioConnectInstall.proof() },
            deviceName: { SkyStudioConnectFlow.deviceName(SCDynamicStoreCopyComputerName(nil, nil) as String?) },
            app: SkyStudioConnectFlow.app(bundleIdentifier: Bundle.main.bundleIdentifier),
            open: { NSWorkspace.shared.open($0) },
            pause: { try? await Task.sleep(for: .seconds($0)) },
            now: Date.init,
            keyOrigin: { await SkyStudioKey.secret.storedOrigin() },
            readKey: { await SkyStudioKey.cache.key() },
            marks: .standard
        )
    }
}

@MainActor
final class SkyStudioConnect: ObservableObject {
    /// The confirmed key's mark (SHA-256 of the key, never the key): a stored Connect key without it is confirmed at launch.
    /// Identity-class name with the SrtFlow prefix (docs/architecture/product-name.md).
    static let confirmedKey = "SrtFlow.skystudio.connectConfirmed.v1"

    enum Phase: Equatable {
        case idle
        /// connect/start on its way.
        case starting
        /// The browser is open; the code to type there.
        case waiting(Waiting)
        /// The key is being stored and confirmed (about a second).
        case finishing
        /// The keychain asks before the key can be saved: Allow… (the key waits in memory).
        case needsPermission
    }

    struct Waiting: Equatable {
        /// As shown: `482 913`.
        var code: String
        var minutes: Int
        /// 3 polls in a row got no answer (it keeps trying).
        var offline: Bool
    }

    @Published private(set) var phase: Phase = .idle
    /// Why the last attempt ended without a connection (nil after a success, a Cancel or a new attempt).
    @Published private(set) var outcome: SkyStudioConnectOutcome?
    /// The line after Disconnect.
    @Published private(set) var note: SkyStudioDisconnectNote?
    /// The stored key's origin, for the Disconnect tooltip (`refreshOrigin`).
    @Published private(set) var keyOrigin: KeychainSecret.Origin?
    @Published private(set) var disconnecting = false
    /// The paste fallback under the Connect row ("Paste a key instead"; opened by itself when Connect is not available).
    @Published var pasteOpen = false

    var services: SkyStudioConnectServices
    private let account: any SkyStudioConnectAccount
    private var generation = 0
    private var attempt: Attempt?
    private var held: Held?
    /// The held key whose end of window is being waited for (one wait per key).
    private var expiring: String?

    private struct Attempt {
        let generation: Int
        let requestID: String
        let verifier: String
        let url: URL
    }

    /// A delivered key the keychain would not take silently: kept in memory until `until` (its confirm window).
    private struct Held {
        let attempt: Attempt
        let key: String
        let until: Date
    }

    init(account: any SkyStudioConnectAccount, services: SkyStudioConnectServices) {
        self.account = account
        self.services = services
    }

    // MARK: The user's clicks (Settings → Sky Studio only)

    /// Connect Sky Studio…
    func connect() {
        guard phase == .idle, !disconnecting else { return }
        generation += 1
        let current = generation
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

    /// Cancel while waiting (or while the keychain asks): nothing gets connected. Sky Studio cancels the request, which also revokes
    /// a key it delivered that SkyCut never confirmed; a poll still on its way finds the attempt superseded.
    func cancel() {
        guard phase != .finishing, let attempt = held?.attempt ?? self.attempt else { return }
        generation += 1
        self.attempt = nil
        held = nil
        phase = .idle
        outcome = nil
        Task { await cancelRequest(attempt) }
    }

    /// Allow… while the keychain asks before the key can be saved: the interactive write (the user's click), then the confirm.
    func allowSavingKey() {
        guard phase == .needsPermission, let held else { return }
        guard services.now() < held.until else {
            Task { await cancelRequest(held.attempt) }
            return end(held.attempt.generation, .didNotFinish)
        }
        phase = .finishing   // at once: a second click finds nothing to do
        self.held = nil
        Task { await install(held, access: .interactive) }
    }

    /// Disconnect: a key Connect made is revoked in Sky Studio first (with its own Bearer), then removed from this Mac; a pasted
    /// one (or one whose origin cannot be read) is only removed here. What happened on each side is said apart (`note`).
    func disconnect() {
        guard phase == .idle, !disconnecting else { return }
        disconnecting = true
        note = nil
        outcome = nil
        Task {
            defer { disconnecting = false }
            let origin = await services.keyOrigin() ?? .paste
            var revoke: SkyStudioConnectRevoke?
            if origin == .connect {
                if case .key(let key) = await services.readKey() { revoke = await services.api.revokeConnectKey(key) }
                else { revoke = .unreachable }
            }
            let refused = await account.removeStoredKey()
            note = SkyStudioDisconnectNote(origin: origin, revoke: revoke, removeRefused: refused)
            if refused == nil { keyOrigin = nil }
        }
    }

    /// The stored key's origin for the Disconnect tooltip; Settings asks when it shows a key.
    func refreshOrigin() async {
        keyOrigin = await services.keyOrigin()
    }

    // MARK: The attempt

    private func begin(_ current: Int) async {
        guard let secret = SkyStudioConnectSecret.make() else { return end(current, .didNotFinish) }
        let proof: String
        switch await services.installProof() {
        case .proof(let value): proof = value
        case .refused(let status): return end(current, .keychainRefused(status))
        }
        guard current == generation else { return }
        let started: SkyStudioConnectStart
        do {
            started = try await services.api.connectStart(challenge: secret.challenge, installProof: proof,
                                                          deviceName: services.deviceName(), app: services.app)
        } catch {
            let outcome = SkyStudioConnectFlow.startOutcome(error)
            if outcome == .unavailable, current == generation { pasteOpen = true }
            return end(current, outcome)
        }
        let ending = Attempt(generation: current, requestID: started.requestID, verifier: secret.verifier, url: services.api.base)
        guard current == generation else { return await cancelRequest(ending) }
        guard let url = SkyStudioConnectFlow.verificationURL(started.verificationURL, requestID: started.requestID, base: services.api.base)
        else {
            await cancelRequest(ending)
            return end(current, .didNotFinish)
        }
        let attempt = Attempt(generation: current, requestID: started.requestID, verifier: secret.verifier, url: url)
        self.attempt = attempt
        phase = .waiting(Waiting(code: SkyStudioConnectFlow.displayCode(started.userCode),
                                 minutes: SkyStudioConnectFlow.minutes(started.expiresIn), offline: false))
        _ = services.open(url)
        await poll(attempt, SkyStudioConnectWait(started: services.now(), expiresIn: started.expiresIn, interval: started.interval))
    }

    private func poll(_ attempt: Attempt, _ start: SkyStudioConnectWait) async {
        var wait = start
        while attempt.generation == generation {
            await services.pause(wait.interval)
            guard attempt.generation == generation else { return }
            let last = wait.givesUp(at: services.now())
            let answer = await services.api.connectPoll(requestID: attempt.requestID, verifier: attempt.verifier)
            if case .approved(let key, let within) = answer {
                return await finish(attempt, key: key, confirmWithin: within)
            }
            guard attempt.generation == generation else { return }
            switch answer {
            case .approved: return
            case .pending(let interval, let expiresIn): wait.pending(interval: interval, expiresIn: expiresIn, now: services.now())
            case .slowDown(let interval): wait.slowDown(interval)
            case .unreachable: wait.failed()
            case .ended(let outcome, let cancel):
                if cancel { await cancelRequest(attempt) }
                return end(attempt.generation, outcome)
            }
            showOffline(wait.offline, for: attempt)
            if last {
                await cancelRequest(attempt)
                return end(attempt.generation, wait.failuresInARow > 0 ? .offline : .expired)
            }
        }
    }

    private func finish(_ attempt: Attempt, key: String, confirmWithin: TimeInterval) async {
        // A superseded attempt's late key is never stored: cancel revokes it (delivered, never confirmed).
        guard attempt.generation == generation else { return await cancelRequest(attempt) }
        await install(Held(attempt: attempt, key: key, until: services.now().addingTimeInterval(confirmWithin)), access: .silent)
    }

    private func install(_ held: Held, access: KeychainSecret.Access) async {
        phase = .finishing
        self.held = nil
        let result = await account.installConnectedKey(held.key, access: access) { [weak self] in
            await self?.confirm(held) ?? .unreachable
        }
        guard held.attempt.generation == generation else { return }
        switch result {
        case .connected:
            attempt = nil
            phase = .idle
            outcome = nil
            pasteOpen = false
            keyOrigin = .connect
        case .needsPermission:
            self.held = held
            phase = .needsPermission
            expire(held)
        case .keychainRefused(let status):
            await cancelRequest(held.attempt)
            end(held.attempt.generation, .keychainRefused(status))
        case .notConfirmed(let answer):
            await cancelRequest(held.attempt)
            end(held.attempt.generation, answer == .unreachable ? .offline : .didNotFinish)
        case .busy:
            await cancelRequest(held.attempt)
            end(held.attempt.generation, .didNotFinish)
        }
    }

    /// connect/confirm with the stored key, asked again (2 s, then 4 s later) while Sky Studio cannot be reached, never past its
    /// confirm window. Confirmed: the mark, so the launch does not ask again.
    private func confirm(_ held: Held) async -> SkyStudioConnectConfirm {
        var answer = SkyStudioConnectConfirm.unreachable
        for round in 0..<3 {
            if round > 0 { await services.pause(Double(round) * 2) }
            answer = await services.api.connectConfirm(key: held.key)
            if answer == .confirmed { services.marks.set(SkyStudioConnectFlow.keyMark(held.key), forKey: Self.confirmedKey) }
            if answer != .unreachable || services.now() >= held.until { break }
        }
        return answer
    }

    /// The key held for Allow… is dropped when its confirm window ends (Sky Studio revokes it then anyway).
    private func expire(_ held: Held) {
        guard expiring != held.key else { return }
        expiring = held.key
        Task {
            await services.pause(max(0, held.until.timeIntervalSince(services.now())))
            expiring = nil
            guard self.held?.key == held.key, phase == .needsPermission else { return }
            await cancelRequest(held.attempt)
            end(held.attempt.generation, .didNotFinish)
        }
    }

    private func showOffline(_ offline: Bool, for attempt: Attempt) {
        guard attempt.generation == generation, case .waiting(var waiting) = phase, waiting.offline != offline else { return }
        waiting.offline = offline
        phase = .waiting(waiting)
    }

    private func end(_ current: Int, _ outcome: SkyStudioConnectOutcome?) {
        guard current == generation else { return }
        attempt = nil
        held = nil
        phase = .idle
        self.outcome = outcome
    }

    private func cancelRequest(_ attempt: Attempt) async {
        await services.api.connectCancel(requestID: attempt.requestID, verifier: attempt.verifier)
    }

    // MARK: The launch

    /// After the launch read `key`: a Connect key stored but never confirmed (SkyCut quit or crashed in between) is confirmed now
    /// (idempotent); one Sky Studio says is dead is removed and "did not finish" shown. A pasted key, a confirmed one, or no answer
    /// (the next launch asks again) changes nothing.
    func confirmAfterLaunch(key: String) async {
        guard services.marks.string(forKey: Self.confirmedKey) != SkyStudioConnectFlow.keyMark(key),
              await services.keyOrigin() == .connect else { return }
        switch await services.api.connectConfirm(key: key) {
        case .confirmed:
            services.marks.set(SkyStudioConnectFlow.keyMark(key), forKey: Self.confirmedKey)
        case .dead:
            if await account.removeStoredKey() == nil, phase == .idle { outcome = .didNotFinish }
        case .refused, .unreachable:
            break
        }
    }
}
