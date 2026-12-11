import Foundation

// The runner checks' fakes (ConnectRunnerChecks): a scripted fake Sky Studio on SkyStudioStub, a fake account (the keychain write
// and the confirm order it sees), and fake services (a clock that moves only when the runner pauses, no browser, no keychain, scratch
// defaults for the confirmed mark). No network, no keychain, nothing of the user's.

/// What the fake Sky Studio answers, by route; the last poll answer repeats. Every request is logged in one ordered list with the
/// fake account's events, so the order "stored, then confirmed" can be checked.
final class ConnectScript: @unchecked Sendable {
    private let lock = NSLock()
    private var startIDs: [String]
    private var startOverride: SkyStudioStub.Reply?
    private var pollReplies: [SkyStudioStub.Reply]
    private var confirmReplies: [SkyStudioStub.Reply]
    private var revokeReply: SkyStudioStub.Reply
    private var polled = 0
    private var events: [String] = []
    /// Called on the loading thread before a poll is answered (its 1-based number).
    var onPoll: ((Int) -> Void)?

    init(ids: [String] = [connectRequestID], start: SkyStudioStub.Reply? = nil, polls: [SkyStudioStub.Reply] = [connectApproved()],
         confirms: [SkyStudioStub.Reply] = [.http(200, #"{"confirmed": true, "revoked": 0}"#)],
         revoke: SkyStudioStub.Reply = .http(200, #"{"revoked": true}"#)) {
        startIDs = ids
        startOverride = start
        pollReplies = polls
        confirmReplies = confirms
        revokeReply = revoke
    }

    func setPolls(_ replies: [SkyStudioStub.Reply]) { lock.withLock { pollReplies = replies } }
    func note(_ event: String) { lock.withLock { events.append(event) } }
    var log: [String] { lock.withLock { events } }
    var polls: Int { lock.withLock { polled } }

    func reply(_ seen: StubSeen) -> SkyStudioStub.Reply {
        let route = String(seen.url.split(separator: "/").suffix(2).joined(separator: "/"))
        let body = connectJSON(seen.body)
        note("\(route) \(body["request_id"] as? String ?? seen.headers["Authorization"] ?? "")")
        switch route {
        case "connect/start":
            return lock.withLock {
                if let startOverride { return startOverride }
                let id = startIDs.count > 1 ? startIDs.removeFirst() : startIDs[0]
                return connectStartReply(id)
            }
        case "connect/poll":
            let (number, reply) = lock.withLock { () -> (Int, SkyStudioStub.Reply) in
                polled += 1
                return (polled, pollReplies.count > 1 ? pollReplies.removeFirst() : pollReplies[0])
            }
            onPoll?(number)
            return reply
        case "connect/confirm":
            return lock.withLock { confirmReplies.count > 1 ? confirmReplies.removeFirst() : confirmReplies[0] }
        case "connect/cancel": return .http(200, #"{"cancelled": true}"#)
        case "key/revoke": return lock.withLock { revokeReply }
        default: return .http(404, #"{"error": {"code": "not_found", "message": "Not here."}}"#)
        }
    }
}

func connectStartReply(_ id: String, address: String? = nil) -> SkyStudioStub.Reply {
    let url = address ?? "http://127.0.0.1:9/app/skycut/connect#\(id)"
    return .http(201, #"{"request_id": "\#(id)", "user_code": "482913", "verification_url": "\#(url)", "expires_in": 600, "interval": 2}"#)
}

/// A pending answer that keeps the deadline 500 s away (so a long gated wait never runs out).
let connectPending = SkyStudioStub.Reply.http(200, #"{"status": "pending", "interval": 2, "expires_in": 500}"#)

func connectApproved(_ key: String = connectKey) -> SkyStudioStub.Reply {
    .http(200, #"{"status": "approved", "key": "\#(key)", "confirm_within": 600}"#)
}

func connectRefusal(_ status: Int, _ code: String, _ extra: String = "") -> SkyStudioStub.Reply {
    .http(status, #"{"error": {"code": "\#(code)", "message": "Sky Studio says \#(code)."\#(extra)}}"#)
}

/// The runner's services, faked: the clock moves only by the runner's pauses (long ones wait while `holdingLong`), the browser is
/// a list of opened addresses, the keychain is two settable answers, the confirmed mark lives in scratch defaults.
final class ConnectFakes: @unchecked Sendable {
    private let lock = NSLock()
    private var clock = moment()
    private var paused: [TimeInterval] = []
    private var holding = false
    var origin: KeychainSecret.Origin? = .connect
    var storedKey: KeychainSecret.ReadResult = .key(connectKey)
    var proof: SkyStudioConnectInstall.Answer = .proof("I" + String(repeating: "p", count: 42))
    var proofsAsked = 0
    var opened: [URL] = []
    let scratch = ScratchDefaults("connect-check")
    /// The scratch suite goes with its fakes (each check also removes it when it is done).
    deinit { scratch.remove() }

    var now: Date { lock.withLock { clock } }
    var pauses: [TimeInterval] { lock.withLock { paused } }
    var holdingLong: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }

    func pause(_ seconds: TimeInterval) async {
        lock.withLock { paused.append(seconds) }
        if seconds >= 100 {
            let end = Date().addingTimeInterval(5)
            while holdingLong, Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
        }
        lock.withLock { clock = clock.addingTimeInterval(seconds) }
        try? await Task.sleep(for: .milliseconds(1))
    }

    func services() -> SkyStudioConnectServices {
        SkyStudioConnectServices(
            api: connectAPI(),
            installProof: { [self] in proofsAsked += 1; return proof },
            deviceName: { "Lu's MacBook Pro" },
            app: "release",
            open: { [self] url in opened.append(url); return true },
            pause: { [self] seconds in await pause(seconds) },
            now: { [self] in now },
            keyOrigin: { [self] in origin },
            readKey: { [self] in storedKey },
            marks: scratch.defaults
        )
    }
}

/// The account as the runner sees it: each install's write answers from `saves` (then `.saved`); the confirm runs only after a
/// write that saved; a key that is not confirmed is dropped again.
@MainActor
final class ConnectFakeAccount: SkyStudioConnectAccount {
    let script: ConnectScript
    var saves: [KeychainSecret.SaveResult] = []
    var removeAnswer: Int32?
    private(set) var writes: [(key: String, access: KeychainSecret.Access)] = []
    private(set) var connectedKey: String?
    private(set) var removed = 0

    init(script: ConnectScript) { self.script = script }

    func installConnectedKey(_ key: String, access: KeychainSecret.Access,
                             confirm: @escaping @MainActor () async -> SkyStudioConnectConfirm) async -> SkyStudioConnectInstalled {
        writes.append((key, access))
        script.note("store \(key)")
        switch saves.isEmpty ? .saved : saves.removeFirst() {
        case .needsPermission: return .needsPermission
        case .failed(let status): return .keychainRefused(status)
        case .saved: break
        }
        let answer = await confirm()
        guard answer == .confirmed else { return .notConfirmed(answer) }
        connectedKey = key
        return .connected
    }

    func removeStoredKey() async -> Int32? {
        removed += 1
        if removeAnswer == nil { connectedKey = nil }
        return removeAnswer
    }
}

@MainActor
func connectEventually(_ seconds: Double = 5, _ predicate: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !predicate(), Date() < end { try? await Task.sleep(for: .milliseconds(3)) }
    return predicate()
}
