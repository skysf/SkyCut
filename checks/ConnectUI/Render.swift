import AppKit
import SwiftUI
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// Off-screen renders of Settings → Sky Studio in every one-click Connect state (scripts/render-sky-studio-connect.sh; 2026-12-11,
// CONNECT0 §7.3): the production SettingsWindowView switched to its Sky Studio pane, driven through the real runner
// (SkyStudioConnect) against a fake Sky Studio on a loopback address and a fake account port, in en / zh-Hans / es, to compare with
// the user's mockups. Three groups, one per run, because the shared account cannot go back once it holds a key: `disconnected` (no key:
// Connect, paste, waiting, every line, finishing, Allow…, the lines after a Disconnect) and `connected` (a stored /me answer: the
// connected rows, a delete the keychain refused) and `refused` (a key Sky Studio no longer accepts). Only images, no verdicts: the behaviour is pinned by
// scripts/check-sky-studio.sh (ConnectChecks). Never a browser, the keychain, the network or credits.

@main enum ConnectRender {
    @MainActor static func main() async {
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
        // The account's key cache never reads the keychain; its /me answer lives in scratch defaults.
        await SkyStudioKey.cache.useReaderForChecks { _ in .key(ConnectRenderHTTP.key) }
        SkyStudioAccount.sharedDefaults = scratch.defaults
        if group != "disconnected" { scratch.defaults.set(ConnectRenderHTTP.storedMe(), forKey: SkyStudioAccount.storedAnswerKey) }
        let port = ConnectRenderAccount()
        let fakes = ConnectRenderFakes(marks: scratch.defaults)
        SkyStudioConnect.sharedSetup = (port, fakes.services())
        SkyStudioSpendStore.shared.setDailyLimit(1_000)
        do {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            if group == "connected" {
                try await ConnectRenderStates.connected(to: out, port: port)
            } else if group == "refused" {
                try await ConnectRenderStates.refused(to: out)
            } else {
                for language in ConnectRenderStates.languages {
                    AppLanguageStore.shared.language = language
                    try await ConnectRenderStates.disconnected(to: out, suffix: ConnectRenderStates.suffix(language), port: port, fakes: fakes)
                }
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

    /// Every state without a key, each reached through the runner the way the user reaches it.
    static func disconnected(to out: URL, suffix: String, port: ConnectRenderAccount, fakes: ConnectRenderFakes) async throws {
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
                             ("10-too-many-keys", .tooManyKeys), ("14-did-not-finish", .used)] {
            try await attempt(poll)
            try await shot(name, out, suffix)
        }
        ConnectRenderHTTP.start = .offline
        try await attempt(.pending)
        try await shot("07-offline", out, suffix)
        ConnectRenderHTTP.start = .tooManyAttempts
        try await attempt(.pending)
        try await shot("17-too-many-tries", out, suffix)
        ConnectRenderHTTP.start = .oldServer
        try await attempt(.pending)
        try await shot("12-not-available-paste", out, suffix)
        connect.pasteOpen = false
        ConnectRenderHTTP.start = .normal
        port.next = .hold
        try await attempt(.approved, until: { connect.phase == .finishing })
        try await shot("08-finishing", out, suffix)
        port.release(.keychainRefused(-25293))
        try await until { connect.outcome != nil }
        try await shot("13-keychain-refused", out, suffix)
        port.next = .answer(.needsPermission)
        try await attempt(.approved, until: { connect.phase == .needsPermission })
        try await shot("09-needs-permission", out, suffix)
        connect.cancel()
        fakes.origin = .paste
        connect.disconnect()
        try await until { connect.note != nil }
        try await shot("15-disconnected-pasted", out, suffix)
        fakes.origin = .connect
        ConnectRenderHTTP.revokeReachable = false
        connect.disconnect()
        try await until { connect.note == .stillActiveThere }
        try await shot("16-disconnected-offline", out, suffix)
        ConnectRenderHTTP.revokeReachable = true
        port.removeAnswer = nil
    }

    static let languages: [AppLanguage] = [.english, .simplifiedChinese, .spanish]
    static func suffix(_ language: AppLanguage) -> String { language == .english ? "en" : language == .simplifiedChinese ? "zh" : "es" }

    /// The connected rows from a stored /me answer, then a delete the keychain refused (the key stays). Each state in every
    /// language before the next, since the runner's note does not go back.
    static func connected(to out: URL, port: ConnectRenderAccount) async throws {
        try await everyLanguage("04-connected", out)
        port.removeAnswer = -25244
        connect.disconnect()
        try await until { connect.note != nil }
        try await everyLanguage("19-disconnect-refused", out)
        port.removeAnswer = nil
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
        for _ in 0..<400 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        guard condition() else { throw AIToolError("Connect render: a state never came (\(connect.phase), \(String(describing: connect.outcome)))") }
    }

    /// The whole Settings window on its Sky Studio pane (the same 750 × 520 the App's window has).
    static func shot(_ name: String, _ out: URL, _ suffix: String) async throws {
        let show = Task { @MainActor in
            for _ in 0..<12 {
                SmokeUIRequests.shared.panel.send("settings:sky_studio")
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
        try await Snapshot.take(SettingsWindowView(), to: out.appendingPathComponent("\(name)-\(suffix).png"), size: CGSize(width: 750, height: 520), looksKey: true)
        show.cancel()
    }
}

/// The runner's account port: holds an install until released, or answers at once; removes nothing for real.
@MainActor
final class ConnectRenderAccount: SkyStudioConnectAccount {
    enum Next { case answer(SkyStudioConnectInstalled), hold }
    var next = Next.answer(.connected)
    var removeAnswer: Int32?
    private var held: CheckedContinuation<SkyStudioConnectInstalled, Never>?

    func installConnectedKey(_ key: String, access: KeychainSecret.Access,
                             confirm: @escaping @MainActor () async -> SkyStudioConnectConfirm) async -> SkyStudioConnectInstalled {
        switch next {
        case .answer(let answer): return answer
        case .hold: return await withCheckedContinuation { held = $0 }
        }
    }

    func release(_ answer: SkyStudioConnectInstalled) {
        next = .answer(.connected)
        held?.resume(returning: answer)
        held = nil
    }

    func removeStoredKey() async -> Int32? { removeAnswer }
}

/// The runner's services for the render: the fake Sky Studio, no browser, no keychain, short real pauses.
final class ConnectRenderFakes: @unchecked Sendable {
    let marks: UserDefaults
    var origin: KeychainSecret.Origin? = .connect
    init(marks: UserDefaults) { self.marks = marks }

    func services() -> SkyStudioConnectServices {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConnectRenderHTTP.self]
        configuration.urlCache = nil
        let api = SkyStudioAPI(session: URLSession(configuration: configuration), base: URL(string: ConnectRenderHTTP.base)!,
                               version: "0.18.90", machine: String(repeating: "a", count: 64))
        return SkyStudioConnectServices(
            api: api, installProof: { .proof("I" + String(repeating: "p", count: 42)) }, deviceName: { "Lu's MacBook Pro" },
            app: "release", open: { _ in true }, pause: { seconds in try? await Task.sleep(nanoseconds: seconds >= 100 ? 60_000_000_000 : 30_000_000) }, now: Date.init,
            keyOrigin: { [self] in origin }, readKey: { .key(ConnectRenderHTTP.key) }, marks: marks
        )
    }
}

/// The fake Sky Studio: start, poll, cancel, revoke and /me, as the state being rendered needs.
final class ConnectRenderHTTP: URLProtocol, @unchecked Sendable {
    enum Start { case normal, offline, tooManyAttempts, oldServer }
    enum Poll { case pending, unreachable, expired, denied, locked, tooManyKeys, used, approved }
    static let base = "http://127.0.0.1/connect-render/api/skycut/v1"
    static let key = "sk-" + String(repeating: "R", count: 43)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var state: (start: Start, poll: Poll, revoke: Bool, meRefused: Bool) = (.normal, .pending, true, false)
    static var start: Start { get { lock.withLock { state.start } } set { lock.withLock { state.start = newValue } } }
    static var poll: Poll { get { lock.withLock { state.poll } } set { lock.withLock { state.poll = newValue } } }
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
        let path = request.url?.path ?? ""
        let id = "q8Jx" + String(repeating: "R", count: 39)
        func refusal(_ status: Int, _ code: String, _ extra: String = "") -> (Int, String) {
            (status, #"{"error": {"code": "\#(code)", "message": "\#(code)"\#(extra)}}"#)
        }
        let answer: (Int, String)?
        switch path.split(separator: "/").suffix(2).joined(separator: "/") {
        case "connect/start":
            switch Self.start {
            case .normal:
                answer = (201, #"{"request_id": "\#(id)", "user_code": "482913", "verification_url": "http://127.0.0.1/app/skycut/connect#\#(id)", "expires_in": 600, "interval": 2}"#)
            case .offline: answer = nil
            case .tooManyAttempts: answer = refusal(429, "too_many_attempts", #", "retry_after": 300"#)
            case .oldServer: answer = refusal(401, "invalid_key")
            }
        case "connect/poll":
            switch Self.poll {
            case .pending: answer = (200, #"{"status": "pending", "interval": 2, "expires_in": 500}"#)
            case .unreachable: answer = nil
            case .expired: answer = refusal(410, "connect_expired")
            case .denied: answer = refusal(403, "connect_denied")
            case .locked: answer = refusal(403, "connect_locked")
            case .tooManyKeys: answer = refusal(409, "too_many_keys", #", "limit": 10"#)
            case .used: answer = refusal(409, "connect_used")
            case .approved: answer = (200, #"{"status": "approved", "key": "\#(Self.key)", "confirm_within": 600}"#)
            }
        case "connect/cancel": answer = (200, #"{"cancelled": true}"#)
        case "key/revoke": answer = Self.revokeReachable ? (200, #"{"revoked": true}"#) : nil
        case "skycut/v1/me", "v1/me":
            answer = Self.meRefused ? (401, #"{"error": {"code": "invalid_key", "message": "This API key was revoked."}}"#)
                : (200, String(data: Self.storedMeBody(), encoding: .utf8)!)
        default: answer = refusal(404, "not_found")
        }
        guard let (status, body) = answer else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func storedMeBody() -> Data {
        (try? JSONSerialization.jsonObject(with: storedMe()) as? [String: Any]).flatMap { $0["me"] }
            .flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data("{}".utf8)
    }
}
