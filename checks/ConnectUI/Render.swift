import AppKit
import SwiftUI
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// Off-screen renders of Settings → Sky Studio in every one-click Connect state (scripts/render-sky-studio-connect.sh; 2026-12-11,
// CONNECT0 Revision 2 §6.1, §7.3): the production SettingsWindowView switched to its Sky Studio pane, driven through the real runner
// (SkyStudioConnect) against a fake Sky Studio on a loopback address, a fake candidate item and a fake account port, in en / zh-Hans /
// es, to compare with the user's mockups. Three groups, one per run, because the shared account cannot go back once it holds a key:
// `disconnected` (no key: Connect, paste, waiting, every line, finishing, Not sure yet, Allow…, the lines after a Disconnect),
// `connected` (a stored /me answer: the connected rows, a reconnect not sure yet) and `refused` (a key
// Sky Studio no longer accepts). Only images, no verdicts: the behaviour is pinned by scripts/check-sky-studio.sh (Connect*Checks).
// Never a browser, the keychain, the network or credits.

@main enum ConnectRender {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        let domain = isolatedRunDomain("com.srtflow.SrtFlow.connectrender")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        NSApplication.shared.setActivationPolicy(.accessory)
        URLCache.shared = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0)
        let environment = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: environment["SRTFLOW_CONNECT_RENDER_OUT"]!)
        let group = environment["SRTFLOW_CONNECT_RENDER_GROUP"] ?? "disconnected"
        URLProtocol.registerClass(ConnectRenderHTTP.self)
        setenv(SkyStudioAPI.baseEnvironmentKey, ConnectRenderHTTP.base, 1)
        let scratch = ScratchDefaults("connect-render")
        defer { scratch.remove() }
        // The account's key cache and origin never read the keychain; its /me answer lives in scratch defaults.
        await SkyStudioKey.cache.useReaderForChecks({ _ in .key(ConnectRenderHTTP.key) }, origin: { .origin(.connect) })
        SkyStudioAccount.sharedDefaults = scratch.defaults
        if group != "disconnected" { scratch.defaults.set(ConnectRenderHTTP.storedMe(), forKey: SkyStudioAccount.storedAnswerKey) }
        let port = ConnectRenderAccount()
        let fakes = ConnectRenderFakes()
        SkyStudioConnect.sharedSetup = (port, fakes.services())
        SkyStudioSpendStore.shared.setDailyLimit(1_000)
        do {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            switch group {
            case "connected": try await ConnectRenderStates.connected(to: out, port: port)
            case "refused": try await ConnectRenderStates.refused(to: out)
            default:
                for language in ConnectRenderStates.languages {
                    AppLanguageStore.shared.language = language
                    try await ConnectRenderStates.disconnected(to: out, suffix: ConnectRenderStates.suffix(language), port: port, fakes: fakes)
                }
                try await ConnectRenderStates.refusedDelete(to: out, port: port)
            }
        } catch {
            print("FAIL: Connect render: \(error)")
            exit(1)
        }
        print("PASS: rendered Settings → Sky Studio (\(group)) in en, zh-Hans and es to \(out.path)")
        exit(0)
    }
}

@MainActor
enum ConnectRenderStates {
    static var connect: SkyStudioConnect { SkyStudioConnect.shared }
    static let languages: [AppLanguage] = [.english, .simplifiedChinese, .spanish]
    static func suffix(_ language: AppLanguage) -> String { language == .english ? "en" : language == .simplifiedChinese ? "zh" : "es" }

    /// Every state without a key, each reached through the runner the way the user reaches it.
    static func disconnected(to out: URL, suffix: String, port: ConnectRenderAccount, fakes: ConnectRenderFakes) async throws {
        // A quiet Disconnect first (a Connect key revoked and removed says nothing): the previous language's last lines go.
        fakes.origin = .origin(.connect)
        port.removeAnswer = .removed
        connect.services.intents.setRevokeUnconfirmed(false)
        connect.settingsOpened()
        connect.disconnect()
        try await until { !connect.disconnecting && connect.note == nil && connect.outcome == nil && !connect.revokeUnconfirmed }
        try await shot("01-not-connected", out, suffix)
        connect.pasteOpen = true
        try await shot("02-paste-key", out, suffix)
        connect.pasteOpen = false
        ConnectRenderHTTP.poll = .pending
        connect.connect()
        try await until { if case .waiting = connect.phase { return true }; return false }
        try await shot("03-waiting", out, suffix)
        ConnectRenderHTTP.poll = .unreachable
        try await until { if case .waiting(let waiting) = connect.phase { return waiting.offline }; return false }
        try await shot("03b-waiting-no-connection", out, suffix)
        connect.cancel()
        for (name, poll) in [("05-expired", ConnectRenderHTTP.Poll.expired), ("06-denied", .denied), ("11-locked", .locked),
                             ("14-did-not-finish", .used)] {
            try await attempt(poll)
            try await shot(name, out, suffix)
        }
        ConnectRenderHTTP.confirm = .tooManyKeys   // 10 keys at activation (the confirm's 409; never a poll answer)
        try await attempt(.approved)
        try await shot("10-too-many-keys", out, suffix)
        ConnectRenderHTTP.confirm = .confirmed
        for (name, start) in [("07-offline", ConnectRenderHTTP.Start.offline), ("23-too-many-tries", .tooManyAttempts),
                              ("12-not-available-paste", .oldServer)] {
            ConnectRenderHTTP.start = start
            try await attempt(.pending)
            try await shot(name, out, suffix)
        }
        connect.pasteOpen = false
        ConnectRenderHTTP.start = .normal
        // The candidate stored, its confirm held: finishing (with Cancel); no answer three times: Not sure yet (mockup 17); then
        // a late answer that the commit was revoked since: the connection ended.
        ConnectRenderHTTP.confirm = .hold
        try await attempt(.approved, until: { connect.phase == .finishing })
        try await shot("08-finishing", out, suffix)
        ConnectRenderHTTP.confirm = .retryLater
        try await until { connect.notSure && connect.phase == .idle }
        try await shot("17-not-sure-yet", out, suffix)
        ConnectRenderHTTP.confirm = .revoked
        connect.settingsOpened()
        try await until { connect.outcome == .connectionEnded }
        try await shot("21-connection-ended", out, suffix)
        ConnectRenderHTTP.confirm = .confirmed
        fakes.candidateWrites = [.failed(-25293)]
        try await attempt(.approved)
        try await shot("13-keychain-refused", out, suffix)
        // An older Disconnect's key Connect removes first, refused silently and from the click too (Codex on PR #604 round 3,
        // finding 4; a resolved attempt's leftover says the same, finding 5): nothing starts, the line says why.
        port.deadKeyAnswers = [.failed(-25308), .failed(-25293)]   // errSecInteractionNotAllowed silently, then refused
        connect.connect()
        try await until { connect.phase == .idle && connect.outcome == .removeRefused(-25293) }
        try await shot("13b-old-key-refused", out, suffix)
        fakes.candidateWrites = [.needsPermission]
        try await attempt(.approved, until: { connect.phase == .needsPermission(.saveCandidate) })
        try await shot("09-needs-permission", out, suffix)
        connect.cancel()
        try await until { connect.phase == .idle && !connect.notSure && fakes.candidate == nil }
        fakes.origin = .origin(.paste)
        connect.disconnect()
        try await until { connect.note != nil }
        try await shot("15-disconnected-pasted", out, suffix)
        fakes.origin = .origin(.connect)
        ConnectRenderHTTP.revokeReachable = false
        connect.disconnect()
        try await until { !connect.disconnecting && connect.revokeUnconfirmed }
        try await shot("16-disconnected-not-confirmed", out, suffix)
        ConnectRenderHTTP.revokeReachable = true
        // A candidate left from before, confirmed at Connect, whose promote the keychain asks about: Allow… stays (Codex on PR #604
        // round 2, finding 6); Allow… then promotes it.
        connect.services.intents.clearAll()   // the Disconnects above asked nothing of this leftover
        fakes.candidate = ConnectRenderFakes.leftover()
        port.promoteAnswers = [.needsPermission, .promoted(candidateLeft: false)]
        connect.connect()
        try await until { connect.phase == .needsPermission(.promote) }
        try await shot("09b-needs-permission-promote", out, suffix)
        connect.allowSavingKey()
        try await until { connect.phase == .idle && connect.resolver.pending == nil }
        fakes.candidate = nil   // the real promote deletes it in the same keychain job; this port does not reach the item
    }

    /// A delete the keychain refused: the key leaves daily use at once (the account forgets it, so the not-connected rows), the line
    /// says so. After every language's other states, so the line never stays into the next language's first pictures.
    static func refusedDelete(to out: URL, port: ConnectRenderAccount) async throws {
        port.removeAnswer = .refused(-25244)
        connect.services.intents.setRevokeUnconfirmed(false)
        connect.settingsOpened()
        connect.disconnect()
        try await until { !connect.disconnecting && connect.note == .removeRefused(-25244) && !connect.revokeUnconfirmed }
        try await everyLanguage("19-disconnect-refused", out)
        // Refused here and not confirmed in Sky Studio: both lines, so Open Sky Studio is never lost (round 2, note 1).
        ConnectRenderHTTP.revokeReachable = false
        connect.disconnect()
        try await until { !connect.disconnecting && connect.note == .removeRefused(-25244) && connect.revokeUnconfirmed }
        try await everyLanguage("19b-disconnect-refused-not-confirmed", out)
        ConnectRenderHTTP.revokeReachable = true
        port.removeAnswer = .removed
    }

    /// The connected rows from a stored /me answer, then a reconnect whose answer is unknown (the line over the connected rows). Each
    /// state in every language before the next.
    static func connected(to out: URL, port: ConnectRenderAccount) async throws {
        try await everyLanguage("04-connected", out)
        ConnectRenderHTTP.confirm = .retryLater
        try await attempt(.approved, until: { connect.notSure && connect.phase == .idle })
        try await everyLanguage("22-reconnect-not-sure-yet", out)
    }

    /// A key Sky Studio refused (revoked in the window): /me answers invalid_key and the problem line offers Connect again.
    static func refused(to out: URL) async throws {
        ConnectRenderHTTP.meRefused = true
        await SkyStudioAccount.shared.refresh()
        try await everyLanguage("18-key-refused", out)
    }

    static func everyLanguage(_ name: String, _ out: URL) async throws {
        for language in languages {
            AppLanguageStore.shared.language = language
            try await shot(name, out, suffix(language))
        }
    }

    /// A fresh attempt that ends (or reaches `until`) with `poll` as every poll's answer.
    static func attempt(_ poll: ConnectRenderHTTP.Poll, until reached: (() -> Bool)? = nil) async throws {
        ConnectRenderHTTP.poll = poll
        connect.connect()
        try await until(reached ?? { connect.phase == .idle && connect.outcome != nil })
    }

    static func until(_ condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        guard condition() else { throw AIToolError("Connect render: a state never came (\(connect.phase), \(String(describing: connect.outcome)))") }
    }

    /// The whole Settings window on its Sky Studio pane (the same 750 × 520 the App's window has), drawn as the front window.
    static func shot(_ name: String, _ out: URL, _ suffix: String) async throws {
        let show = Task { @MainActor in
            for _ in 0..<12 {
                SmokeUIRequests.shared.panel.send("settings:sky_studio")
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
        try await Snapshot.take(SettingsWindowView(), to: out.appendingPathComponent("\(name)-\(suffix).png"), size: CGSize(width: 750, height: 520),
                                looksKey: true)
        show.cancel()
    }
}

/// The runner's account port: promote answers from `promoteAnswers` (then promoted), Disconnect's local half as set.
@MainActor
final class ConnectRenderAccount: SkyStudioConnectAccount {
    var removeAnswer = SkyStudioConnectRemove.removed
    var promoteAnswers: [SkyStudioConnectPromote] = []
    var isBusy: Bool { false }
    func connectActivity(_ activity: SkyStudioConnectActivity) {}
    func promote(_ candidate: SkyStudioConnectCandidate, item: KeychainSecret.Content,
                 access: KeychainSecret.Access) async -> SkyStudioConnectPromote {
        promoteAnswers.isEmpty ? .promoted(candidateLeft: false) : promoteAnswers.removeFirst()
    }
    func connectionEnded() async {}
    func removeStoredKey(expected: KeychainSecret.Content?, mark: String?) async -> SkyStudioConnectRemove { removeAnswer }
    /// An older Disconnect's key Connect removes first: answers from `deadKeyAnswers` (then none is left).
    var deadKeyAnswers: [KeychainSecret.RemoveResult] = []
    func removeDeadKey(_ access: KeychainSecret.Access) async -> KeychainSecret.RemoveResult {
        deadKeyAnswers.isEmpty ? .removed : deadKeyAnswers.removeFirst()
    }
}

/// The runner's services for the render: the fake Sky Studio, an in-memory candidate item, no browser, no keychain, short pauses.
final class ConnectRenderFakes: @unchecked Sendable {
    var origin = KeychainSecret.StoredOrigin.origin(.connect)
    var candidate: SkyStudioConnectCandidate?
    var candidateWrites: [KeychainSecret.SaveResult] = []

    func services() -> SkyStudioConnectServices {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConnectRenderHTTP.self]
        configuration.urlCache = nil
        let api = SkyStudioAPI(session: URLSession(configuration: configuration), base: URL(string: ConnectRenderHTTP.base)!,
                               version: "0.18.90", machine: String(repeating: "a", count: 64))
        let store = SkyStudioConnectCandidateStore(
            read: { [self] _ in candidate.map { .candidate($0, $0.itemContent) } ?? .none },
            store: { [self] value, _ in
                let answer = candidateWrites.isEmpty ? .saved : candidateWrites.removeFirst()
                if answer == .saved { candidate = value }
                return answer
            },
            delete: { [self] _, _ in candidate = nil; return .removed })
        return SkyStudioConnectServices(
            api: api, installProof: { .proof("I" + String(repeating: "p", count: 42)) }, deviceName: { "Lu's MacBook Pro" },
            app: "release", machineHash: String(repeating: "a", count: 64), open: { _, _ in true },
            pause: { seconds in try? await Task.sleep(nanoseconds: seconds >= 100 ? 60_000_000_000 : 30_000_000) }, now: Date.init,
            keyOrigin: { [self] in origin }, dailyContent: { _ in .content(.of(ConnectRenderHTTP.key)) },
            readKeyAndOrigin: { [self] in (.key(ConnectRenderHTTP.key), origin) }, candidate: store,
            intents: .memory()
        )
    }

    /// A candidate left from before (its attempt began on the render's daily key).
    static func leftover() -> SkyStudioConnectCandidate {
        SkyStudioConnectCandidate(key: "sk-" + String(repeating: "C", count: 43), requestID: "q8Jx" + String(repeating: "R", count: 39),
                                  codeVerifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", attempt: "left-from-before",
                                  machineHash: String(repeating: "a", count: 64), confirmBy: Date().addingTimeInterval(600),
                                  dailyBefore: KeychainSecret.digest(ConnectRenderHTTP.key))
    }
}

/// The fake Sky Studio: start, poll, confirm (held while a state is drawn), cancel, revoke and /me, as each state needs.
final class ConnectRenderHTTP: URLProtocol, @unchecked Sendable {
    enum Start { case normal, offline, tooManyAttempts, oldServer }
    enum Poll { case pending, unreachable, expired, denied, locked, tooManyKeys, used, approved }
    enum Confirm { case confirmed, hold, retryLater, revoked, expired, tooManyKeys }
    static let base = "http://127.0.0.1/connect-render/api/skycut/v1"
    static let key = "sk-" + String(repeating: "R", count: 43)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = (start: Start.normal, poll: Poll.pending, confirm: Confirm.confirmed, revoke: true, meRefused: false)
    static var start: Start { get { lock.withLock { state.start } } set { lock.withLock { state.start = newValue } } }
    static var poll: Poll { get { lock.withLock { state.poll } } set { lock.withLock { state.poll = newValue } } }
    static var confirm: Confirm { get { lock.withLock { state.confirm } } set { lock.withLock { state.confirm = newValue } } }
    static var revokeReachable: Bool { get { lock.withLock { state.revoke } } set { lock.withLock { state.revoke = newValue } } }
    static var meRefused: Bool { get { lock.withLock { state.meRefused } } set { lock.withLock { state.meRefused = newValue } } }

    /// The stored /me answer of the connected group: a free account with a purchase page, 65 credits.
    static func storedMe() -> Data {
        let now = Date(), time = ISO8601DateFormatter()
        let me: [String: Any] = [
            "account": ["id": "connect-render", "email": "you@example.com"], "credits": ["balance": 65],
            "skycut": ["plan": "free", "features": ["mcp": true, "watermark": true, "recipes": false],
                       "valid_until": time.string(from: now.addingTimeInterval(86_400)), "max_running_jobs": 3,
                       "upgrade_url": "http://127.0.0.1/connect-render/pro", "recharge_url": "http://127.0.0.1/connect-render/credits"],
            "server_time": time.string(from: now)
        ]
        let decoded = try! SkyStudioJSON.decoder().decode(SkyStudioMe.self, from: JSONSerialization.data(withJSONObject: me))
        return try! SkyStudioJSON.encoder().encode(SkyStudioStoredAnswer(me: decoded, receivedAt: now))
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "127.0.0.1" && (request.url?.path.hasPrefix("/connect-render/") ?? false)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let (status, body) = answer(path: request.url?.path ?? "") else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func answer(path: String) -> (Int, String)? {
        let id = "q8Jx" + String(repeating: "R", count: 39)
        func refusal(_ status: Int, _ code: String, _ extra: String = "", message: String? = nil) -> (Int, String) {
            (status, #"{"error": {"code": "\#(code)", "message": "\#(message ?? code)"\#(extra)}}"#)
        }
        switch path.split(separator: "/").suffix(2).joined(separator: "/") {
        case "connect/start":
            switch Self.start {
            case .normal:
                return (201, #"{"request_id": "\#(id)", "user_code": "048213", "verification_url": "http://127.0.0.1/app/skycut/connect#\#(id)", "expires_in": 600, "interval": 2}"#)
            case .offline: return nil
            case .tooManyAttempts: return refusal(429, "too_many_attempts", #", "retry_after": 300"#)
            case .oldServer: return refusal(401, "invalid_key")
            }
        case "connect/poll":
            switch Self.poll {
            case .pending: return (200, #"{"status": "pending", "interval": 2, "expires_in": 500}"#)
            case .unreachable: return nil
            case .expired: return refusal(410, "connect_expired")
            case .denied: return refusal(403, "connect_denied")
            case .locked: return refusal(403, "connect_locked")
            case .tooManyKeys: return refusal(409, "too_many_keys", #", "limit": 10"#)
            case .used: return refusal(409, "connect_used")
            case .approved: return (200, #"{"status": "approved", "key": "sk-\#(String(repeating: "C", count: 43))", "confirm_within": 600}"#)
            }
        case "connect/confirm":
            // Held: this loading thread waits (at most 20 s) until the state is drawn and the next answer chosen.
            let deadline = Date().addingTimeInterval(20)
            while Self.confirm == .hold, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
            switch Self.confirm {
            case .confirmed, .hold: return (200, #"{"confirmed": true, "revoked": 0}"#)
            case .retryLater: return refusal(503, "retry_later", #", "retry_after": 2"#)
            case .revoked: return refusal(410, "connect_revoked")
            case .expired: return refusal(410, "connect_expired")
            case .tooManyKeys: return refusal(409, "too_many_keys", #", "limit": 10"#)
            }
        case "connect/cancel": return (200, #"{"cancelled": true, "status": "cancelled"}"#)
        case "key/revoke": return Self.revokeReachable ? (200, #"{"revoked": true}"#) : nil
        case "v1/me":
            return Self.meRefused ? refusal(401, "invalid_key", message: "This API key was revoked.") : (200, String(data: Self.storedMeBody(), encoding: .utf8)!)
        default: return refusal(404, "not_found")
        }
    }

    private static func storedMeBody() -> Data {
        (try? JSONSerialization.jsonObject(with: storedMe()) as? [String: Any]).flatMap { $0["me"] }
            .flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data("{}".utf8)
    }
}
