import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// One-click «Connect Sky Studio» with real App objects (CONNECT0 Revision 2 §6.1, §7.2): the runner (SkyStudioConnect) on the real
// SkyStudioAccount and router, a fake Sky Studio for Connect's routes (ConnectAccountHTTP) beside the plan checks' fake for /me
// (PlanSkyStudio), the keychain's reads and origin injected (PlanKeychain) and the daily key's writes replaced (SkyStudioKey.writes):
// 1. a Connect in progress is unsettled for AI calls (FREE1 round 5: aiReadiness): while the browser wait runs (in the Settings
//    runner: the account itself is not `checking`), a cloud call answers account_checking with retry_after 2 at once and asks
//    nothing, get_status says `checking: true`, an edit and skycut_guide answer as usual; a candidate waiting for Allow… gives
//    cloud calls the keychain reason instead (the user's to click, never retried); after the promote the same call goes through;
// 2. the promote through the real account: one write with the generation the attempt started with, then a new generation and /me
//    asked; never the voice standing-grant migration (full access on, no migration mark), which a legacy key's silent and
//    interactive reads do start and a Connect key's reads or a new paste never do; a delete the keychain refuses takes the key out
//    of daily use at once and is remembered for the next launch;
// 3. late answers for an older generation are dropped: /me (connect_revoked ended the daily key while it was on its way) and the
//    legacy key's grant read (nothing more is asked or recorded for it);
// 4. review round 1 of PR #604: macOS's dialog waiting during Connect's interactive promote and during Allow…'s read gives AI calls
//    the keychain reason, never account_checking; a Disconnect's delete and the launch's retry of a refused delete, bound to the
//    generation they began with, never delete a key pasted since.
// Runs right after PlanChecks (the account started, on PlanSkyStudio's key and a free answer) and leaves it as it found it.
// PlanSkyStudio logs every request ("METHOD /path" below the API base, /me included).
// Never the user's keychain, never the network.
@MainActor enum ConnectAccountChecks {
    static func run(root: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        let access = AIAccessStore.shared, mode = access.mode
        defer { access.setMode(mode) }
        access.setMode(.full)   // the migration only ever runs in full access: its absence below means something
        let writes = ConnectAccountWrites()
        SkyStudioKey.writes = writes.fake
        defer { SkyStudioKey.writes = .keychain }
        PlanKeychain.store(true)
        PlanSkyStudio.hold(false)

        // A legacy key (no origin attribute) starts the migration: it asks Sky Studio for the account's standing grant.
        await SkyStudioKey.cache.useReaderForChecks(PlanKeychain.read, origin: { .legacy })
        await migrates("a silent read of a legacy key (stored before Connect)", true, require) { await account.refresh() }
        await migrates("an interactive read (Allow…) of a legacy key", true, require) { await account.allowKeychain() }
        await migrates("a new paste, even over a legacy item", false, require) { await account.saveKey(PlanSkyStudio.key) }
        await lateGrantDropped(require: require)
        await SkyStudioKey.cache.useReaderForChecks(PlanKeychain.read, origin: { .origin(.connect) })
        await migrates("a Connect key's read", false, require) { await account.refresh() }
        await migrates("an interactive read (Allow…) of a Connect key", false, require) { await account.allowKeychain() }
        await refusedDelete(writes: writes, require: require)

        await refusedWhileAllowPending(require: require)
        await waitAndPromote(root: root, project: project, writes: writes, require: require)
        await lateAnswerDropped(require: require)
        await keychainDialogReadiness(writes: writes, require: require)
        await disconnectBoundToItsKey(writes: writes, require: require)
        await deadKeyRetryBoundToItsKey(writes: writes, require: require)

        await SkyStudioKey.cache.useReaderForChecks(PlanKeychain.read)
        PlanSkyStudio.answer = .me(plan: "free", watermark: true)
        await account.refresh()
        require(account.license.basis == .server && account.exportsWithWatermark, "left on a free answer, as PlanChecks left it: \(account.license)")
    }

    /// Whether `action` starts the voice standing-grant migration (its first step reads the account's grant), the once-per-Mac
    /// mark cleared first and an earlier migration finished.
    private static func migrates(_ name: String, _ expected: Bool, _ require: (Bool, String) -> Void, _ action: () async -> Void) async {
        await quiet()
        UserDefaults.standard.removeObject(forKey: SkyStudioVoiceStanding.migratedKey)
        let before = PlanSkyStudio.requests.count
        await action()
        let started = await PlanRouter.until(seconds: expected ? 5 : 0.5) {
            PlanSkyStudio.requests.dropFirst(before).contains { $0.hasSuffix("/voices/consent-grant") }
        }
        require(started == expected, "\(name) \(expected ? "starts" : "never starts") the voice standing-grant migration")
    }

    /// An earlier migration has finished: no request to the fake for 300 ms (at most 5 s).
    private static func quiet() async {
        var count = PlanSkyStudio.requests.count, still = Date()
        let end = Date().addingTimeInterval(5)
        while Date() < end, Date().timeIntervalSince(still) < 0.3 {
            try? await Task.sleep(for: .milliseconds(20))
            if PlanSkyStudio.requests.count != count { count = PlanSkyStudio.requests.count; still = Date() }
        }
    }

    /// A legacy key's grant read whose answer arrives after the account changed (a new key generation, as a promote or a paste
    /// makes; moved on just before the fake answers): nothing more is asked or recorded for the old key.
    private static func lateGrantDropped(require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        await quiet()
        UserDefaults.standard.removeObject(forKey: SkyStudioVoiceStanding.migratedKey)
        let generation = account.keyGeneration, keyGeneration = SkyStudioKey.generation
        PlanSkyStudio.beforeNextGrantAnswer { keyGeneration.bump() }
        let before = PlanSkyStudio.requests.count
        await account.refresh()
        let asked = await PlanRouter.until(seconds: 5) { PlanSkyStudio.requests.dropFirst(before).contains { $0.hasSuffix("/consent-grant") } }
        PlanSkyStudio.beforeNextGrantAnswer(nil)
        try? await Task.sleep(for: .milliseconds(400))
        let since = Array(PlanSkyStudio.requests.dropFirst(before))
        require(asked && account.keyGeneration > generation && since.filter({ $0.hasSuffix("/consent-grant") }).count == 1
                    && !since.contains { $0.hasSuffix("/models") },
                "a legacy key's late grant answer after the account changed: nothing more asked or recorded: \(since)")
    }

    /// Disconnect's local half when the keychain refuses the delete: the key leaves daily use at once (no key, every read answers
    /// missing although the item still reads), remembered for the next launch's retry; a paste brings a key back and clears both.
    private static func refusedDelete(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        writes.removeAnswer = .failed(-25244)
        let mark = SkyStudioConnectFlow.keyMark(PlanSkyStudio.key)
        let removed = await account.removeStoredKey(expected: account.keyGeneration, mark: mark)
        let read = await SkyStudioKey.keyWithoutPrompt()
        require(removed == .refused(-25244) && !account.hasKey && read == .missing
                    && SkyStudioAccount.sharedDefaults.string(forKey: SkyStudioAccount.deadKeyPendingKey) == mark,
                "a refused delete takes the key out of daily use at once and remembers it for the next launch: \(removed), \(read)")
        writes.removeAnswer = .removed
        await account.saveKey(PlanSkyStudio.key)
        let back = await SkyStudioKey.keyWithoutPrompt()
        require(account.hasKey && back == .key(PlanSkyStudio.key) && SkyStudioAccount.sharedDefaults.string(forKey: SkyStudioAccount.deadKeyPendingKey) == nil,
                "a paste afterwards brings a key back and clears the pending delete: \(back)")
    }

    /// A Connect in progress (the browser wait, in the Settings runner): a cloud call answers account_checking with retry_after 2
    /// at once and asks nothing, get_status says checking, an edit and skycut_guide answer as usual; the promote is one silent
    /// write with the attempt's generation, then a new generation and /me, never the migration; then the same call goes through.
    private static func waitAndPromote(root: URL, project: VideoEditProject, writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        ConnectAccountHTTP.install()
        defer { ConnectAccountHTTP.uninstall() }
        ConnectAccountHTTP.approved = false
        let runner = SkyStudioConnect(account: account, services: ConnectAccountHTTP.services())
        let generation = account.keyGeneration
        require(account.aiReadiness() == .ready, "before the Connect the account is ready (the key, a free answer in force)")
        runner.connect()
        let waiting = await PlanRouter.until(seconds: 5) { if case .waiting = runner.phase { return true }; return false }
        require(waiting && !account.checking && account.aiReadiness() == .checking,
                "the browser wait runs in the Settings runner (the account itself not checking), and AI calls see it unsettled")
        guard let background = PlanRouter.background(root: root, name: "connect-wait", state: project.state) else {
            return require(false, "a background project for the edit during the wait: \(OpenProjects.shared.failure ?? "")")
        }
        defer { _ = OpenProjects.shared.close(background) }
        let sent = PlanSkyStudio.requests.count, started = Date()
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: "connect-wait")
        let edit = await PlanRouter.call(.setText, ["project": .string(background.shortID), "text": "Connect"], session: "connect-wait")
        let guide = await PlanRouter.call(.skycutGuide, ["topic": "rules"], session: "connect-wait")
        let status = await PlanRouter.call(.getStatus, [:], session: "connect-wait")
        require(voices.failed && voices.payload?["code"] == "account_checking" && voices.payload?["retry_after"] == 2,
                "during the Connect a cloud call answers account_checking with retry_after 2: \(voices.text.prefix(160))")
        require(!edit.failed && !guide.failed && !status.failed && Date().timeIntervalSince(started) < 5,
                "during the Connect an edit, skycut_guide and get_status answer at once: \(edit.text.prefix(120))")
        require(status.payload?["skycut_plan"]?["checking"] == true,
                "get_status says checking during the Connect: \(status.payload?["skycut_plan"]?.encodedString().prefix(160) ?? "none")")
        require(PlanSkyStudio.since(sent).isEmpty, "nothing reached Sky Studio during the Connect's wait: \(PlanSkyStudio.since(sent))")
        let asked = PlanSkyStudio.meAsked, quiet = PlanSkyStudio.requests.count
        ConnectAccountHTTP.approved = true
        let promoted = await PlanRouter.until(seconds: 10) { runner.phase == .idle && runner.keyOrigin == .origin(.connect) }
        require(promoted && writes.promotes.count == 1, "the confirmed candidate is promoted once through the account: \(runner.phase), \(writes.promotes)")
        require(writes.promotes.first?.expected == generation && writes.promotes.first?.silent == true,
                "the promote expects the generation the attempt started with, and writes silently")
        require(account.keyGeneration > generation, "a new key generation after the promote")
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked && account.aiReadiness() == .ready },
                "the promote asks /me under the new generation, and the account is ready again")
        try? await Task.sleep(for: .milliseconds(300))
        require(!PlanSkyStudio.since(quiet).contains { $0.contains("consent-grant") },
                "a Connect promote never migrates the voice standing grant (full access, no migration mark)")
        let after = await PlanRouter.call(.listVoices, ["include": "mine"], session: "connect-wait")
        require(!after.failed, "after the promote the same cloud call goes through: \(after.text.prefix(160))")
    }

    /// A candidate waiting for Allow… (the keychain asks before it can be saved): cloud calls get the keychain reason, never
    /// account_checking (the user's to click: no retry loop); Cancel puts the account back.
    private static func refusedWhileAllowPending(require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        ConnectAccountHTTP.install()
        defer { ConnectAccountHTTP.uninstall() }
        ConnectAccountHTTP.approved = true
        let runner = SkyStudioConnect(account: account, services: ConnectAccountHTTP.services(candidateWrite: .needsPermission))
        runner.connect()
        let asking = await PlanRouter.until(seconds: 5) { runner.phase == .needsPermission(.saveCandidate) }
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: "connect-allow")
        require(asking && account.aiReadiness() == .failed(.needsKeychainPermission) && voices.failed
                    && voices.payload?["code"] != "account_checking" && voices.text.contains("Allow…"),
                "a candidate waiting for Allow…: cloud calls get the keychain reason, not account_checking: \(voices.text.prefix(200))")
        runner.cancel()
        require(await PlanRouter.until(seconds: 5) { runner.phase == .idle && account.aiReadiness() == .ready },
                "Cancel: the account is ready again")
        ConnectAccountHTTP.approved = false
    }

    /// macOS's dialog waiting for the user (Codex on PR #604, finding 7): during Connect's interactive promote and Allow…'s read,
    /// AI calls hear the keychain reason, never account_checking for as long as it waits; the bounded /me after it is checking.
    private static func keychainDialogReadiness(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        await SkyStudioKey.cache.useReaderForChecks(PlanKeychain.read, origin: { .origin(.connect) })
        PlanSkyStudio.answer = .me(plan: "free", watermark: true)
        writes.holdInteractive = true
        let generation = account.keyGeneration
        let promoting = Task { @MainActor in await account.promote(PlanSkyStudio.key, expected: generation, access: .interactive) }
        let entered = await PlanRouter.until(seconds: 5) { writes.interactiveWaiting }
        let duringPromote = account.aiReadiness()
        let voices = await PlanRouter.call(.listVoices, ["include": "mine"], session: "connect-dialog")
        writes.holdInteractive = false
        _ = await promoting.value
        require(entered && duringPromote == .failed(.needsKeychainPermission) && voices.failed && voices.payload?["code"] != "account_checking"
                    && voices.text.contains("Allow…"),
                "an interactive promote waiting on the dialog: the keychain reason, not account_checking: \(voices.text.prefix(160))")
        require(await PlanRouter.until(seconds: 5) { account.aiReadiness() == .ready }, "the dialog answered: ready after its /me")
        // Allow…: its interactive read held (the cache emptied first, so the read really goes to the keychain's stand-in).
        await SkyStudioKey.cache.remember(nil)
        PlanKeychain.hold(true)
        let reads = PlanKeychain.reads
        let allowing = Task { @MainActor in await account.allowKeychain() }
        let reading = await PlanRouter.until(seconds: 5) { PlanKeychain.reads > reads }
        let duringAllow = account.aiReadiness()
        PlanKeychain.hold(false)
        await allowing.value
        require(reading && duringAllow == .failed(.needsKeychainPermission), "Allow…'s read waiting on the dialog: the keychain reason too")
        require(await PlanRouter.until(seconds: 5) { account.aiReadiness() == .ready }, "Allow… answered: ready again")
    }

    /// An old Disconnect's delete is bound to the key it began with (Codex on PR #604, finding 3): a key stored since stays.
    private static func disconnectBoundToItsKey(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        let began = account.keyGeneration
        await account.saveKey(PlanSkyStudio.key)   // a paste after the Disconnect began
        let removed = await account.removeStoredKey(expected: began, mark: SkyStudioConnectFlow.keyMark(PlanSkyStudio.key))
        let read = await SkyStudioKey.keyWithoutPrompt()
        require(removed == .superseded && account.hasKey && read == .key(PlanSkyStudio.key)
                    && SkyStudioAccount.sharedDefaults.string(forKey: SkyStudioAccount.deadKeyPendingKey) == nil,
                "a key pasted after Disconnect began is never deleted by it: \(removed), \(read)")
    }

    /// The launch's retry of a delete the keychain refused is bound to the generation it began with (Codex on PR #604, finding 3):
    /// the same key pasted again while the retry's read is out is the user's newest key, never deleted, never kept out of use.
    private static func deadKeyRetryBoundToItsKey(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared, defaults = SkyStudioAccount.sharedDefaults
        writes.removeAnswer = .removed
        defaults.set(SkyStudioConnectFlow.keyMark(PlanSkyStudio.key), forKey: SkyStudioAccount.deadKeyPendingKey)
        let removals = writes.removals.count, reads = PlanKeychain.reads
        PlanKeychain.hold(true)
        let retry = Task { @MainActor in await account.retryDeadKeyDelete() }
        let reading = await PlanRouter.until(seconds: 5) { PlanKeychain.reads > reads }
        await account.saveKey(PlanSkyStudio.key)   // pasted again while the retry's read is out
        let pasted = account.keyGeneration
        PlanKeychain.hold(false)
        await retry.value
        let made = Array(writes.removals.dropFirst(removals))
        let read = await SkyStudioKey.keyWithoutPrompt()
        require(reading && made.count == 1 && made.allSatisfy { !$0.holds } && account.keyGeneration == pasted && account.hasKey
                    && read == .key(PlanSkyStudio.key) && defaults.string(forKey: SkyStudioAccount.deadKeyPendingKey) == nil,
                "the launch's retry never deletes a key pasted while its read is out, nor keeps it out of use: \(made), \(read)")
    }

    /// connect_revoked ends the daily key's generation: a /me answer still on its way for it is not adopted.
    private static func lateAnswerDropped(require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        let asked = PlanSkyStudio.meAsked
        let refresh = Task { @MainActor in await account.refresh() }
        _ = await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked }
        await account.connectionEnded()
        PlanSkyStudio.hold(false)
        await refresh.value
        require(account.stored == nil && account.license.plan != .pro,
                "a /me answer for the generation connect_revoked ended is dropped: \(account.license)")
    }
}

/// The daily key's writes, replaced: every promote recorded (its expectation and access), answered saved; saves and removes too.
final class ConnectAccountWrites: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(expected: Int, silent: Bool)] = []
    private var removed: [(expected: Int, holds: Bool)] = []
    private var removing = KeychainSecret.RemoveResult.removed
    private var holding = false, waiting = false
    var promotes: [(expected: Int, silent: Bool)] { lock.withLock { recorded } }
    /// Every remove asked for: the generation it expected and whether that still held (a delete really made).
    var removals: [(expected: Int, holds: Bool)] { lock.withLock { removed } }
    /// An interactive promote waits while set (macOS's dialog waiting for the user); `interactiveWaiting` once it does.
    var holdInteractive: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }
    var interactiveWaiting: Bool { lock.withLock { waiting } }
    var removeAnswer: KeychainSecret.RemoveResult {
        get { lock.withLock { removing } }
        set { lock.withLock { removing = newValue } }
    }

    var fake: SkyStudioKeyWrites {
        SkyStudioKeyWrites(
            save: { _, _, _, expecting in expecting.holds ? .saved : .stale },
            promote: { [self] _, access, expecting in
                lock.withLock { recorded.append((expecting.value, access == .silent)) }
                while access == .interactive, holdInteractive {
                    lock.withLock { waiting = true }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                lock.withLock { waiting = false }
                return expecting.holds ? .saved : .stale
            },
            remove: { [self] expecting, _ in
                lock.withLock { removed.append((expecting.value, expecting.holds)) }
                return expecting.holds ? removeAnswer : .stale
            })
    }
}

/// Connect's routes for these checks: start, a poll that stays pending until `approved` (then PlanSkyStudio's key, so the account's
/// /me after the promote reaches PlanSkyStudio), confirm, cancel. The candidate item is in memory.
final class ConnectAccountHTTP: URLProtocol, @unchecked Sendable {
    static let base = "http://127.0.0.1/connect-account/api/skycut/v1"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var approval = false
    static var approved: Bool {
        get { lock.withLock { approval } }
        set { lock.withLock { approval = newValue } }
    }

    static func install() { URLProtocol.registerClass(ConnectAccountHTTP.self) }
    static func uninstall() { URLProtocol.unregisterClass(ConnectAccountHTTP.self) }

    @MainActor static func services(candidateWrite: KeychainSecret.SaveResult = .saved) -> SkyStudioConnectServices {
        final class Item: @unchecked Sendable { var candidate: SkyStudioConnectCandidate? }
        let item = Item()
        return SkyStudioConnectServices(
            api: SkyStudioAPI(base: URL(string: base)!, machine: String(repeating: "c", count: 64)),
            installProof: { .proof("I" + String(repeating: "p", count: 42)) }, deviceName: { "Check Mac" }, app: "release",
            machineHash: String(repeating: "c", count: 64), open: { _ in true },
            // Short pauses quick; a confirm window (Allow… pending) long enough to be looked at.
            pause: { try? await Task.sleep(for: .milliseconds($0 >= 100 ? 10_000 : min(50, $0 * 10))) }, now: Date.init,
            keyOrigin: { .origin(.connect) }, readKey: { .key(PlanSkyStudio.key) },
            candidate: SkyStudioConnectCandidateStore(read: { _ in item.candidate.map { .candidate($0) } ?? .none },
                                                      write: { value, _ in
                                                          if candidateWrite == .saved { item.candidate = value }
                                                          return candidateWrite
                                                      },
                                                      delete: { item.candidate = nil; return true }),
            exits: .memory())
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "127.0.0.1" && (request.url?.path.hasPrefix("/connect-account/") ?? false)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let id = "c0nn3ct" + String(repeating: "A", count: 36)
        let body: String
        switch (request.url?.path ?? "").split(separator: "/").suffix(2).joined(separator: "/") {
        case "connect/start":
            body = #"{"request_id": "\#(id)", "user_code": "048213", "verification_url": "http://127.0.0.1/app/skycut/connect#\#(id)", "expires_in": 600, "interval": 2}"#
        case "connect/poll":
            body = Self.approved ? #"{"status": "approved", "key": "\#(PlanSkyStudio.key)", "confirm_within": 600}"#
                : #"{"status": "pending", "interval": 2, "expires_in": 500}"#
        case "connect/confirm": body = #"{"confirmed": true, "revoked": 0}"#
        default: body = #"{"cancelled": true, "status": "cancelled"}"#
        }
        let status = request.url?.path.hasSuffix("/connect/start") == true ? 201 : 200
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
