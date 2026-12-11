import Foundation

// The runner checks' fakes (ConnectRunnerChecks, ConnectCandidateChecks, ConnectInstallChecks): a scripted fake Sky Studio on
// SkyStudioStub, a fake candidate item, a fake account (generations, promote, Disconnect's local half) and fake services (a clock that
// moves only when the runner pauses, no browser, no keychain). Every request and every fake event goes into one ordered log, so
// orders ("candidate stored, then confirmed, then promoted") can be checked. No network, no keychain, nothing of the user's.

final class ConnectScript: @unchecked Sendable {
    private let lock = NSLock()
    private var startIDs: [String]
    private var startOverride: SkyStudioStub.Reply?
    private var pollReplies: [SkyStudioStub.Reply]
    private var confirmReplies: [SkyStudioStub.Reply]
    private var cancelReplies: [SkyStudioStub.Reply]
    private var revokeReply: SkyStudioStub.Reply
    private var polled = 0
    private var events: [String] = []
    /// Called on the loading thread before a poll is answered (its 1-based number).
    var onPoll: ((Int) -> Void)?
    /// Called on the loading thread before a confirm, a cancel or a revoke is answered (to hold it, or change the account meanwhile).
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    var onRevoke: (() -> Void)?

    init(ids: [String] = [connectRequestID], start: SkyStudioStub.Reply? = nil, polls: [SkyStudioStub.Reply] = [connectApproved()],
         confirms: [SkyStudioStub.Reply] = [connectConfirmed], cancels: [SkyStudioStub.Reply] = [.http(200, #"{"cancelled": true, "status": "cancelled"}"#)],
         revoke: SkyStudioStub.Reply = .http(200, #"{"revoked": true}"#)) {
        startIDs = ids
        startOverride = start
        pollReplies = polls
        confirmReplies = confirms
        cancelReplies = cancels
        revokeReply = revoke
    }

    func setPolls(_ replies: [SkyStudioStub.Reply]) { lock.withLock { pollReplies = replies } }
    func setConfirms(_ replies: [SkyStudioStub.Reply]) { lock.withLock { confirmReplies = replies } }
    func setCancels(_ replies: [SkyStudioStub.Reply]) { lock.withLock { cancelReplies = replies } }
    func note(_ event: String) { lock.withLock { events.append(event) } }
    var log: [String] { lock.withLock { events } }
    var polls: Int { lock.withLock { polled } }
    func count(_ prefix: String) -> Int { log.filter { $0.hasPrefix(prefix) }.count }

    func reply(_ seen: StubSeen) -> SkyStudioStub.Reply {
        let route = String(seen.url.split(separator: "/").suffix(2).joined(separator: "/"))
        let body = connectJSON(seen.body)
        let who = seen.headers["Authorization"].map { " " + $0 } ?? ""
        note("\(route) \(body["request_id"] as? String ?? "")\(who)")
        func next(_ replies: inout [SkyStudioStub.Reply]) -> SkyStudioStub.Reply { replies.count > 1 ? replies.removeFirst() : replies[0] }
        switch route {
        case "connect/start":
            return lock.withLock {
                if let startOverride { return startOverride }
                return connectStartReply(startIDs.count > 1 ? startIDs.removeFirst() : startIDs[0])
            }
        case "connect/poll":
            let (number, reply) = lock.withLock { () -> (Int, SkyStudioStub.Reply) in
                polled += 1
                return (polled, next(&pollReplies))
            }
            onPoll?(number)
            return reply
        case "connect/confirm":
            onConfirm?()
            return lock.withLock { next(&confirmReplies) }
        case "connect/cancel":
            onCancel?()
            return lock.withLock { next(&cancelReplies) }
        case "key/revoke":
            onRevoke?()
            return lock.withLock { revokeReply }
        default: return .http(404, #"{"error": {"code": "not_found", "message": "Not here."}}"#)
        }
    }
}

func connectStartReply(_ id: String, address: String? = nil) -> SkyStudioStub.Reply {
    let url = address ?? "http://127.0.0.1:9/app/skycut/connect#\(id)"
    return .http(201, #"{"request_id": "\#(id)", "user_code": "048213", "verification_url": "\#(url)", "expires_in": 600, "interval": 2}"#)
}

/// A pending answer that keeps the deadline 500 s away (so a long gated wait never runs out).
let connectPending = SkyStudioStub.Reply.http(200, #"{"status": "pending", "interval": 2, "expires_in": 500}"#)
let connectConfirmed = SkyStudioStub.Reply.http(200, #"{"confirmed": true, "revoked": 1}"#)

func connectApproved(_ key: String = connectKey) -> SkyStudioStub.Reply {
    .http(200, #"{"status": "approved", "key": "\#(key)", "confirm_within": 600}"#)
}

func connectRefusal(_ status: Int, _ code: String, _ extra: String = "") -> SkyStudioStub.Reply {
    .http(status, #"{"error": {"code": "\#(code)", "message": "Sky Studio says \#(code)."\#(extra)}}"#)
}

/// The candidate item, faked: what it holds, every write (and its access), scripted write answers, deletes.
final class ConnectCandidateFake: @unchecked Sendable {
    private let lock = NSLock()
    private var held: SkyStudioConnectCandidate?
    private var written: [(SkyStudioConnectCandidate, KeychainSecret.Access)] = []
    private var answers: [KeychainSecret.SaveResult] = []
    private var silentRead: SkyStudioConnectCandidateItem.Read?
    private var deleted = 0
    private var deleteAnswers: [Bool] = []
    /// Holds an interactive write until released (macOS's dialog waiting for the user).
    var interactiveWriteHold: ConnectHold?
    let script: ConnectScript

    init(script: ConnectScript) { self.script = script }

    var stored: SkyStudioConnectCandidate? {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
    var writes: [(SkyStudioConnectCandidate, KeychainSecret.Access)] { lock.withLock { written } }
    var deletes: Int { lock.withLock { deleted } }
    func answerWrites(_ results: [KeychainSecret.SaveResult]) { lock.withLock { answers = results } }
    /// What the next deletes answer (false: the keychain refused, the item stays); then they succeed.
    func answerDeletes(_ results: [Bool]) { lock.withLock { deleteAnswers = results } }
    /// What a silent read answers instead of the item (`.needsPermission`: only Allow…'s interactive read gets it).
    func answerSilentRead(_ read: SkyStudioConnectCandidateItem.Read?) { lock.withLock { silentRead = read } }

    func store() -> SkyStudioConnectCandidateStore {
        SkyStudioConnectCandidateStore(
            read: { [self] interactive in
                lock.withLock {
                    if !interactive, let silentRead { return silentRead }
                    return held.map { .candidate($0) } ?? .none
                }
            },
            write: { [self] candidate, access in
                script.note("candidate \(candidate.intent.rawValue) \(access == .silent ? "silent" : "interactive")")
                if access == .interactive, let hold = interactiveWriteHold {
                    await Task.detached { hold.wait() }.value
                }
                return lock.withLock {
                    written.append((candidate, access))
                    let answer = answers.isEmpty ? .saved : answers.removeFirst()
                    if answer == .saved { held = candidate }
                    return answer
                }
            },
            delete: { [self] in
                lock.withLock {
                    let removes = deleteAnswers.isEmpty ? true : deleteAnswers.removeFirst()
                    script.note(removes ? "candidate deleted" : "candidate delete refused")
                    if removes { deleted += 1; held = nil }
                    return removes
                }
            }
        )
    }
}

/// The runner's services, faked: the clock moves only by the runner's pauses (long ones wait while `holdingLong`), the browser is
/// a list of opened addresses, the daily key's origin and read are settable.
final class ConnectFakes: @unchecked Sendable {
    private let lock = NSLock()
    private var clock = moment()
    private var paused: [TimeInterval] = []
    private var holding = false
    var origin: KeychainSecret.StoredOrigin = .origin(.connect)
    var dailyKey: KeychainSecret.ReadResult = .key(connectDailyKey)
    var proof: SkyStudioConnectInstall.Answer = .proof("I" + String(repeating: "p", count: 42))
    var proofsAsked = 0
    var opened: [URL] = []
    let candidate: ConnectCandidateFake
    /// The exits made durable (in memory, shared by every runner built on these fakes: a restart keeps them).
    let exits = SkyStudioConnectExits.memory()

    init(script: ConnectScript) { candidate = ConnectCandidateFake(script: script) }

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
            machineHash: connectMachine,
            open: { [self] url in opened.append(url); return true },
            pause: { [self] seconds in await pause(seconds) },
            now: { [self] in now },
            keyOrigin: { [self] in origin },
            readKey: { [self] in dailyKey },
            candidate: candidate.store(),
            exits: exits
        )
    }
}

/// The daily key before Connect (the old connection) in these checks.
let connectDailyKey = "sk-" + String(repeating: "D", count: 43)

/// The account as the runner sees it: a generation; promote answers from `promotes` (else promoted while `expected` holds, stale
/// otherwise) and, when promoted, holds the key and drops the candidate item as the real one-job promote does.
@MainActor
final class ConnectFakeAccount: SkyStudioConnectAccount {
    let script: ConnectScript
    let candidate: ConnectCandidateFake
    var generation = 0
    var promotes: [SkyStudioConnectPromote] = []
    var removeAnswer = SkyStudioConnectRemove.removed
    private(set) var promoted: [(key: String, expected: Int, access: KeychainSecret.Access)] = []
    private(set) var committedKey: String? = connectDailyKey
    private(set) var ended = 0
    private(set) var removed = 0
    /// Other account work in flight (an ask, Allow) for the next `busyReads` reads of isBusy, then free: the runner must wait it out
    /// before a promote or a delete (a promote or delete while still busy is recorded).
    var busyReads = 0
    private(set) var promotedWhileBusy = false
    private(set) var removedWhileBusy = false
    /// Every activity the runner reported, in order (deduplicated); the last is what AI calls see now.
    private(set) var activities: [SkyStudioConnectActivity] = [.none]

    var isBusy: Bool {
        guard busyReads > 0 else { return false }
        busyReads -= 1
        return true
    }

    init(script: ConnectScript, candidate: ConnectCandidateFake) {
        self.script = script
        self.candidate = candidate
    }

    var keyGeneration: Int { generation }

    /// The one-job promote wrote the daily key but the keychain refused deleting the candidate item.
    var promoteLeavesCandidate = false

    func promote(_ key: String, expected: Int, access: KeychainSecret.Access) async -> SkyStudioConnectPromote {
        if busyReads > 0 { promotedWhileBusy = true }
        promoted.append((key, expected, access))
        script.note("promote \(key) \(access == .silent ? "silent" : "interactive")")
        let answer = promotes.isEmpty ? (expected == generation ? .promoted : .stale) : promotes.removeFirst()
        if answer == .promoted {
            committedKey = key
            if !promoteLeavesCandidate { candidate.stored = nil }
            generation += 1
        }
        return answer
    }

    func connectionEnded() async {
        ended += 1
        generation += 1
    }

    /// A paste in Settings (outside the runner): the daily key replaced, a new generation.
    func paste(_ key: String) {
        committedKey = key
        generation += 1
    }

    /// Every delete asked: the generation it was bound to and the key's mark.
    private(set) var removals: [(expected: Int, mark: String?)] = []

    func removeStoredKey(expected: Int, mark: String?) async -> SkyStudioConnectRemove {
        if busyReads > 0 { removedWhileBusy = true }
        removals.append((expected, mark))
        guard expected == generation else { return .superseded }   // a key stored since: untouched
        removed += 1
        script.note("daily key removed")
        committedKey = nil
        generation += 1
        return removeAnswer
    }

    func connectActivity(_ activity: SkyStudioConnectActivity) {
        if activities.last != activity { activities.append(activity) }
    }
}

/// Holds a fake answer on its loading thread until the check has seen the state before it (at most 5 s).
final class ConnectHold: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    func release() { lock.withLock { released = true } }
    func wait() {
        let end = Date().addingTimeInterval(5)
        while !lock.withLock({ released }), Date() < end { Thread.sleep(forTimeInterval: 0.002) }
    }
}

@MainActor
func connectEventually(_ seconds: Double = 5, _ predicate: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !predicate(), Date() < end { try? await Task.sleep(for: .milliseconds(3)) }
    return predicate()
}

/// A runner on the fakes; the stub answers from `script`. A previous check's runner, released, may still finish its round: a short
/// settle first, so it never answers to this script.
@MainActor
func makeConnectRunner(_ script: ConnectScript) async -> (SkyStudioConnect, ConnectFakes, ConnectFakeAccount) {
    try? await Task.sleep(for: .milliseconds(40))
    SkyStudioStub.reset { script.reply($0) }
    let fakes = ConnectFakes(script: script)
    let account = ConnectFakeAccount(script: script, candidate: fakes.candidate)
    return (SkyStudioConnect(account: account, services: fakes.services()), fakes, account)
}

/// A candidate as the item would hold it, for launch and leftover checks.
func connectCandidate(_ intent: SkyStudioConnectCandidate.Intent, confirmBy: Date = moment(600)) -> SkyStudioConnectCandidate {
    SkyStudioConnectCandidate(key: connectKey, requestID: connectRequestID, codeVerifier: connectVerifier, attempt: "left-from-before",
                              machineHash: connectMachine, confirmBy: confirmBy, intent: intent)
}
