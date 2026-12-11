import Foundation
@testable import SrtFlow

// The plan checks' fakes (PlanChecks): Sky Studio on a loopback address and the keychain's read, so nothing leaves the Mac, the
// user's keychain is never read and no credit can be spent.
// - PlanSkyStudio (a URLProtocol): `/me` answers what the check sets (held until released when asked to); `/voices` an empty
//   library; `/characters/<id>` one ready character. Any other path (a model list, a quote, a job) is refused and remembered:
//   the Stop and swapped-project checks require that none was asked.
// - PlanKeychain: the reader of SkyCut's in-memory key cache (KeychainSecretCache.useReaderForChecks): answers the fake key,
//   held until released (the launch's read still on its way).

final class PlanSkyStudio: URLProtocol, @unchecked Sendable {
    enum Answer {
        case me(Data)
        case refused

        static func me(plan: String, watermark: Bool, machineLimited: Bool = false, validFor: TimeInterval = 86_400) -> Answer {
            let now = Date()
            let time = ISO8601DateFormatter()
            var skycut: [String: Any] = [
                "plan": plan, "features": ["mcp": plan != "free", "watermark": watermark, "recipes": plan == "pro"],
                "valid_until": time.string(from: now.addingTimeInterval(validFor)), "max_running_jobs": 3
            ]
            if plan == "trial" {
                skycut["trial_started_at"] = time.string(from: now.addingTimeInterval(-86_400))
                skycut["trial_ends_at"] = time.string(from: now.addingTimeInterval(6 * 86_400))
            }
            // Pro has no purchase page to offer; the other plans do (as Sky Studio's /me while sales are open), so a free
            // watermark note (the purchase page) never reads like a Pro one (the email).
            if plan == "pro" { skycut["paid_until"] = time.string(from: now.addingTimeInterval(30 * 86_400)) }
            else { skycut["upgrade_url"] = "http://127.0.0.1/plan-check/skycut/pro" }
            if machineLimited {
                skycut["plan_reason"] = "machine_limit_reached"
                skycut["machines"] = ["limit": 2, "used": 2, "current_allowed": false]
            }
            let me: [String: Any] = ["account": ["id": "plan-check", "email": "plan-check@example.com"], "credits": ["balance": 0],
                                     "skycut": skycut, "server_time": time.string(from: now)]
            return .me((try? JSONSerialization.data(withJSONObject: me)) ?? Data())
        }
    }

    static let base = "http://127.0.0.1/plan-check/api/skycut/v1"
    static let key = "sk-" + String(repeating: "P", count: 43)
    static let characterID = "6f1d4b5e-8c2a-4f3b-9d1e-2a7c5b8e9f01"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = false
    nonisolated(unsafe) private static var asked = 0
    nonisolated(unsafe) private static var current = Answer.refused
    nonisolated(unsafe) private static var otherPaths: [String] = []
    nonisolated(unsafe) private static var grantHook: (@Sendable () -> Void)?

    static var meAsked: Int { lock.withLock { asked } }
    /// Every request that was neither /me, /voices nor a character (a model list, a quote, a job…).
    static var others: [String] { lock.withLock { otherPaths } }
    /// What `/me` answers next (set by the check on the main thread, read on the loading thread: under the lock).
    static var answer: Answer {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    static func install() {
        lock.withLock { asked = 0 }
        URLProtocol.registerClass(PlanSkyStudio.self)
    }

    static func hold(_ value: Bool) { lock.withLock { held = value } }
    /// ConnectAccountChecks: runs once, on the loading thread, when the next read of the voice standing grant arrives, before its
    /// answer (holding that answer would hold every request: custom protocols share one loading thread).
    static func beforeNextGrantAnswer(_ hook: (@Sendable () -> Void)?) { lock.withLock { grantHook = hook } }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "127.0.0.1" && (request.url?.path.hasPrefix("/plan-check/") ?? false)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.path ?? ""
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.key)" else { return notHere() }
        if path.hasSuffix("/voices") { return reply(200, Data(#"{"voices": [], "next_cursor": null}"#.utf8)) }
        if path.hasSuffix("/characters/" + Self.characterID) {
            let revision = String(repeating: "a", count: 64)
            return reply(200, Data(#"{"character": {"id": "\#(Self.characterID)", "revision": "\#(revision)", "status": "ready", "images": {}}}"#.utf8))
        }
        guard path.hasSuffix("/me") else {
            Self.lock.withLock { Self.otherPaths.append(path) }
            if path.hasSuffix("/consent-grant"),
               let hook = Self.lock.withLock({ () -> (@Sendable () -> Void)? in defer { Self.grantHook = nil }; return Self.grantHook }) { hook() }
            return notHere()
        }
        Self.lock.withLock { Self.asked += 1 }
        // Held: this loading thread waits (at most 20 s) until the check releases the answer, then answers on its own thread.
        let deadline = Date().addingTimeInterval(20)
        while Self.lock.withLock({ Self.held }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        switch Self.answer {
        case .me(let data): reply(200, data)
        case .refused: reply(401, Data(#"{"error": {"code": "invalid_key", "message": "This API key was revoked."}}"#.utf8))
        }
    }

    private func notHere() {
        reply(404, Data(#"{"error": {"code": "not_found", "message": "Not here."}}"#.utf8))
    }

    private func reply(_ status: Int, _ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json", "Content-Length": String(data.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The keychain's silent read as the plan checks give it to SkyCut's key cache: the fake key, held until released.
enum PlanKeychain {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = false
    nonisolated(unsafe) private static var count = 0

    static var reads: Int { lock.withLock { count } }
    static func hold(_ value: Bool) { lock.withLock { held = value } }

    @Sendable static func read(_ access: KeychainSecret.Access) async -> KeychainSecret.ReadResult {
        lock.withLock { count += 1 }
        while lock.withLock({ held }) { try? await Task.sleep(for: .milliseconds(10)) }
        return .key(PlanSkyStudio.key)
    }
}
