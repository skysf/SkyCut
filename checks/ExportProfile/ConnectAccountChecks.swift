import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// One-click «Connect Sky Studio» with real App objects (CONNECT0 Revision 2 §6.1, §7.2): the runner (SkyStudioConnect) on the real
// SkyStudioAccount and router, a fake Sky Studio for Connect's routes (ConnectAccountHTTP) beside the plan checks' fake for /me
// (PlanSkyStudio), the keychain's reads and origin injected (PlanKeychain) and the daily key's writes replaced (SkyStudioKey.writes):
// 1. while the browser wait runs the account is not `checking`: an edit and skycut_guide answer at once, and get_status reads the
//    committed account (#603's account step never waits for the browser);
// 2. the promote through the real account: one write with the generation the attempt started with, then a new generation and /me
//    asked; never the voice standing-grant migration (full access on, no migration mark), which a legacy key's silent and
//    interactive reads do start and a Connect key's reads or a new paste never do; a delete the keychain refuses takes the key out
//    of daily use at once and is remembered for the next launch;
// 3. late answers for an older generation are dropped: /me (connect_revoked ended the daily key while it was on its way) and the
//    legacy key's grant read (nothing more is asked or recorded for it).
// Runs right after PlanChecks (the account started, on PlanSkyStudio's key and a free answer) and leaves it as it found it.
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

        await waitAndPromote(root: root, project: project, writes: writes, require: require)
        await lateAnswerDropped(require: require)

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
        let before = PlanSkyStudio.others.count
        await action()
        let started = await PlanRouter.until(seconds: expected ? 5 : 0.5) {
            PlanSkyStudio.others.dropFirst(before).contains { $0.hasSuffix("/voices/consent-grant") }
        }
        require(started == expected, "\(name) \(expected ? "starts" : "never starts") the voice standing-grant migration")
    }

    /// An earlier migration has finished: no request to the fake for 300 ms (at most 5 s).
    private static func quiet() async {
        var count = PlanSkyStudio.others.count, still = Date()
        let end = Date().addingTimeInterval(5)
        while Date() < end, Date().timeIntervalSince(still) < 0.3 {
            try? await Task.sleep(for: .milliseconds(20))
            if PlanSkyStudio.others.count != count { count = PlanSkyStudio.others.count; still = Date() }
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
        let before = PlanSkyStudio.others.count
        await account.refresh()
        let asked = await PlanRouter.until(seconds: 5) { PlanSkyStudio.others.dropFirst(before).contains { $0.hasSuffix("/consent-grant") } }
        PlanSkyStudio.beforeNextGrantAnswer(nil)
        try? await Task.sleep(for: .milliseconds(400))
        let since = Array(PlanSkyStudio.others.dropFirst(before))
        require(asked && account.keyGeneration > generation && since.filter({ $0.hasSuffix("/consent-grant") }).count == 1
                    && !since.contains { $0.hasSuffix("/models") },
                "a legacy key's late grant answer after the account changed: nothing more asked or recorded: \(since)")
    }

    /// Disconnect's local half when the keychain refuses the delete: the key leaves daily use at once (no key, every read answers
    /// missing although the item still reads), remembered for the next launch's retry; a paste brings a key back and clears both.
    private static func refusedDelete(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        writes.removeAnswer = .failed(-25244)
        let removed = await account.removeStoredKey()
        let read = await SkyStudioKey.keyWithoutPrompt()
        require(removed == .refused(-25244) && !account.hasKey && read == .missing
                    && SkyStudioAccount.sharedDefaults.bool(forKey: SkyStudioAccount.deadKeyPendingKey),
                "a refused delete takes the key out of daily use at once and remembers it for the next launch: \(removed), \(read)")
        writes.removeAnswer = .removed
        await account.saveKey(PlanSkyStudio.key)
        let back = await SkyStudioKey.keyWithoutPrompt()
        require(account.hasKey && back == .key(PlanSkyStudio.key) && !SkyStudioAccount.sharedDefaults.bool(forKey: SkyStudioAccount.deadKeyPendingKey),
                "a paste afterwards brings a key back and clears the pending delete: \(back)")
    }

    /// The browser wait never holds the account; the promote is one generation-checked write, a new generation, /me asked, no migration.
    private static func waitAndPromote(root: URL, project: VideoEditProject, writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        ConnectAccountHTTP.install()
        ConnectAccountHTTP.approved = false
        let runner = SkyStudioConnect(account: account, services: ConnectAccountHTTP.services())
        let generation = account.keyGeneration
        runner.connect()
        let waiting = await PlanRouter.until(seconds: 5) { if case .waiting = runner.phase { return true }; return false }
        require(waiting && !account.checking, "the browser wait runs in the Settings runner, never the account's checking: \(runner.phase)")
        guard let background = PlanRouter.background(root: root, name: "connect-wait", state: project.state) else {
            return require(false, "a background project for the edit during the wait: \(OpenProjects.shared.failure ?? "")")
        }
        defer { _ = OpenProjects.shared.close(background) }
        let id = JSONValue.string(background.shortID)
        let started = Date()
        let edit = await PlanRouter.call(.setText, ["project": id, "text": "Connect"], session: "connect-wait")
        let guide = await PlanRouter.call(.skycutGuide, ["topic": "rules"], session: "connect-wait")
        let status = await PlanRouter.call(.getStatus, [:], session: "connect-wait")
        require(!edit.failed && !guide.failed && !status.failed && Date().timeIntervalSince(started) < 5,
                "during the wait an edit, skycut_guide and get_status answer at once: \(edit.text.prefix(120)) / \(status.text.prefix(120))")
        require(status.payload?["skycut_plan"]?["source"]?.stringValue == "sky_studio",
                "get_status reads the committed account during the wait: \(status.payload?["skycut_plan"]?.encodedString().prefix(200) ?? "none")")
        let asked = PlanSkyStudio.meAsked, quiet = PlanSkyStudio.others.count
        ConnectAccountHTTP.approved = true
        let promoted = await PlanRouter.until(seconds: 10) { runner.phase == .idle && runner.keyOrigin == .origin(.connect) }
        require(promoted && writes.promotes.count == 1, "the confirmed candidate is promoted once through the account: \(runner.phase), \(writes.promotes)")
        require(writes.promotes.first?.expected == generation && writes.promotes.first?.silent == true,
                "the promote expects the generation the attempt started with, and writes silently")
        require(account.keyGeneration > generation, "a new key generation after the promote")
        require(await PlanRouter.until(seconds: 5) { PlanSkyStudio.meAsked > asked && !account.checking }, "the promote asks /me under the new generation")
        try? await Task.sleep(for: .milliseconds(300))
        require(!PlanSkyStudio.others.dropFirst(quiet).contains { $0.contains("consent-grant") },
                "a Connect promote never migrates the voice standing grant (full access, no migration mark)")
        ConnectAccountHTTP.uninstall()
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
    private var removing = KeychainSecret.RemoveResult.removed
    var promotes: [(expected: Int, silent: Bool)] { lock.withLock { recorded } }
    var removeAnswer: KeychainSecret.RemoveResult {
        get { lock.withLock { removing } }
        set { lock.withLock { removing = newValue } }
    }

    var fake: SkyStudioKeyWrites {
        SkyStudioKeyWrites(
            save: { _, _, _, expecting in expecting.holds ? .saved : .stale },
            promote: { [self] _, access, expecting in
                lock.withLock { recorded.append((expecting.value, access == .silent)) }
                return expecting.holds ? .saved : .stale
            },
            remove: { [self] expecting in expecting.holds ? removeAnswer : .stale })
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

    @MainActor static func services() -> SkyStudioConnectServices {
        final class Item: @unchecked Sendable { var candidate: SkyStudioConnectCandidate? }
        let item = Item()
        return SkyStudioConnectServices(
            api: SkyStudioAPI(base: URL(string: base)!, machine: String(repeating: "c", count: 64)),
            installProof: { .proof("I" + String(repeating: "p", count: 42)) }, deviceName: { "Check Mac" }, app: "release",
            machineHash: String(repeating: "c", count: 64), open: { _ in true },
            pause: { try? await Task.sleep(for: .milliseconds(min(50, $0 * 10))) }, now: Date.init,
            keyOrigin: { .origin(.connect) }, readKey: { .key(PlanSkyStudio.key) },
            candidate: SkyStudioConnectCandidateStore(read: { _ in item.candidate.map { .candidate($0) } ?? .none },
                                                      write: { value, _ in item.candidate = value; return .saved },
                                                      delete: { item.candidate = nil; return true }))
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
