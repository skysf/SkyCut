import Foundation

// The runner checks' fakes (ConnectRunnerChecks, ConnectCandidateChecks, ConnectInstallChecks, ConnectLeftoverChecks): a scripted
// fake Sky Studio on SkyStudioStub, a fake candidate item and a fake daily item that check the content a write or delete names (as
// the real keychain jobs do), a fake account (promote, Disconnect's local half) and fake services (a clock that moves only when the
// runner pauses, no browser, no keychain). Every request and every fake event goes into one ordered log, so orders ("candidate
// stored, then confirmed, then promoted") can be checked. No network, no keychain, nothing of the user's.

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
    /// Called on the loading thread before a start, a confirm, a cancel or a revoke is answered (to hold it, or change the account
    /// meanwhile).
    var onStart: (() -> Void)?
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
    func setRevoke(_ reply: SkyStudioStub.Reply) { lock.withLock { revokeReply = reply } }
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
            onStart?()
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
let connectConfirmedRepeat = SkyStudioStub.Reply.http(200, #"{"confirmed": true, "repeat": true}"#)

func connectApproved(_ key: String = connectKey) -> SkyStudioStub.Reply {
    .http(200, #"{"status": "approved", "key": "\#(key)", "confirm_within": 600}"#)
}

func connectRefusal(_ status: Int, _ code: String, _ extra: String = "") -> SkyStudioStub.Reply {
    .http(status, #"{"error": {"code": "\#(code)", "message": "Sky Studio says \#(code)."\#(extra)}}"#)
}

/// The daily `api-key` item, faked (the fake account writes it, the services read it): the key it holds and its origin.
final class ConnectDailyItem: @unchecked Sendable {
    var key: String? = connectDailyKey
    var origin: KeychainSecret.StoredOrigin = .origin(.connect)
    /// What Disconnect's read answers instead of the key (the keychain asking, refusing).
    var readOverride: KeychainSecret.ReadResult?
    var content: KeychainSecret.Content { key.map(KeychainSecret.Content.of) ?? .absent }
}

/// The candidate item, faked: what it holds, every write (and its access), scripted write and delete answers; a write lands only
/// where none is and a delete only while it holds the content named, as the real keychain jobs check.
final class ConnectCandidateFake: @unchecked Sendable {
    private let lock = NSLock()
    private var held: SkyStudioConnectCandidate?
    private var written: [(SkyStudioConnectCandidate, KeychainSecret.Access)] = []
    private var answers: [KeychainSecret.SaveResult] = []
    private var silentRead: SkyStudioConnectCandidateItem.Read?
    private var deleted = 0
    private var deleteAnswers: [Bool] = []
    /// Holds an interactive write until released (macOS's dialog waiting for the user: counted in KeychainDialogs meanwhile).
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

    /// The item's delete, as the real one checks it: only while it holds `expecting` (logged with its access).
    func remove(_ expecting: KeychainSecret.Content, _ access: KeychainSecret.Access = .silent) -> KeychainSecret.RemoveResult {
        lock.withLock {
            let content = held.map(\.itemContent) ?? .absent
            guard content == expecting else { return .stale }
            if content == .absent { return .removed }
            let removes = deleteAnswers.isEmpty ? true : deleteAnswers.removeFirst()
            script.note((removes ? "candidate deleted" : "candidate delete refused") + (access == .silent ? "" : " interactive"))
            guard removes else { return .failed(-25244) }
            deleted += 1
            held = nil
            return .removed
        }
    }

    func store() -> SkyStudioConnectCandidateStore {
        SkyStudioConnectCandidateStore(
            read: { [self] interactive in
                lock.withLock {
                    if !interactive, let silentRead { return silentRead }
                    return held.map { .candidate($0, $0.itemContent) } ?? .none
                }
            },
            store: { [self] candidate, access in
                script.note("candidate stored \(access == .silent ? "silent" : "interactive")")
                if access == .interactive, let hold = interactiveWriteHold {
                    await KeychainDialogs.during { await Task.detached { hold.wait() }.value }
                }
                return lock.withLock {
                    written.append((candidate, access))
                    let answer = answers.isEmpty ? (held == nil ? .saved : .stale) : answers.removeFirst()
                    if answer == .saved { held = candidate }
                    return answer
                }
            },
            delete: { [self] expecting, access in remove(expecting, access) }
        )
    }
}

/// The runner's services, faked: the clock moves only by the runner's pauses (long ones wait while `holdingLong`; a pause cut short
/// moves nothing), the browser is a list of opened addresses, the daily item is shared with the fake account.
final class ConnectFakes: @unchecked Sendable {
    private let lock = NSLock()
    private var clock = moment()
    private var paused: [TimeInterval] = []
    private var holding = false
    let daily = ConnectDailyItem()
    /// What the attempt's start reads of the daily item instead of its content (the keychain asking, refusing).
    var dailyContentAnswer: KeychainSecret.ContentRead?
    /// Holds the attempt's read of the daily item until released (it then reads what the item holds by then).
    var dailyReadHold: ConnectHold?
    private(set) var dailyContentReads: [KeychainSecret.Access] = []
    var proof: SkyStudioConnectInstall.Answer = .proof("I" + String(repeating: "p", count: 42))
    var proofsAsked = 0
    var opened: [URL] = []
    let candidate: ConnectCandidateFake
    /// What the user asked (in memory, shared by every runner built on these fakes: a restart keeps them); each new record is
    /// noted in the script's log ("intent cancel <attempt>"), so "recorded before acting" can be checked.
    let intents: SkyStudioConnectIntents

    init(script: ConnectScript) {
        candidate = ConnectCandidateFake(script: script)
        final class Store { var records: [SkyStudioConnectIntents.Record] = []; var revoke = false }
        let store = Store()
        intents = SkyStudioConnectIntents(
            load: { store.records },
            save: { records in
                for record in records where !store.records.contains(record) { script.note("intent \(record.kind.rawValue) \(record.attempt)") }
                store.records = records
            },
            revokeUnconfirmed: { store.revoke }, setRevokeUnconfirmed: { store.revoke = $0 })
    }

    var origin: KeychainSecret.StoredOrigin {
        get { daily.origin }
        set { daily.origin = newValue }
    }
    /// Disconnect's read of the daily key (nil: the key the item holds).
    var dailyKey: KeychainSecret.ReadResult? {
        get { daily.readOverride }
        set { daily.readOverride = newValue }
    }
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
            while holdingLong, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        }
        guard !Task.isCancelled else { return }
        lock.withLock { clock = clock.addingTimeInterval(seconds) }
        try? await Task.sleep(for: .milliseconds(1))
    }

    @MainActor
    func services() -> SkyStudioConnectServices {
        SkyStudioConnectServices(
            api: connectAPI(),
            installProof: { [self] in proofsAsked += 1; return proof },
            deviceName: { "Lu's MacBook Pro" },
            app: "release",
            machineHash: connectMachine,
            open: { [self] url, _ in opened.append(url); return true },
            pause: { [self] seconds in await pause(seconds) },
            now: { [self] in now },
            keyOrigin: { [self] in daily.origin },
            dailyContent: { [self] access in
                dailyContentReads.append(access)
                if let hold = dailyReadHold { await Task.detached { hold.wait() }.value }
                if let answer = dailyContentAnswer, access == .silent || answer != .needsPermission { return answer }
                return .content(daily.content)
            },
            readKeyAndOrigin: { [self] in
                (daily.readOverride ?? daily.key.map(KeychainSecret.ReadResult.key) ?? .missing, daily.key == nil ? .none : daily.origin)
            },
            candidate: candidate.store(),
            intents: intents
        )
    }
}

/// The daily key before Connect (the old connection) in these checks.
let connectDailyKey = "sk-" + String(repeating: "D", count: 43)

/// The account as the runner sees it: promote answers from `promotes` (else as the real job checks: promoted while the daily item
/// still holds the candidate's `daily_before`, or this very key; stale otherwise) and, when promoted, holds the key and drops the
/// candidate item while it holds what was named, as the real one-job promote does.
@MainActor
final class ConnectFakeAccount: SkyStudioConnectAccount {
    let script: ConnectScript
    let candidate: ConnectCandidateFake
    let daily: ConnectDailyItem
    var promotes: [SkyStudioConnectPromote] = []
    var removeAnswer = SkyStudioConnectRemove.removed
    private(set) var promoted: [(key: String, dailyBefore: String, access: KeychainSecret.Access)] = []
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

    init(script: ConnectScript, candidate: ConnectCandidateFake, daily: ConnectDailyItem) {
        self.script = script
        self.candidate = candidate
        self.daily = daily
    }

    var committedKey: String? { daily.key }

    /// The one-job promote wrote the daily key but the keychain refused deleting the candidate item.
    var promoteLeavesCandidate = false
    /// Holds the promote (its keychain job) until released.
    var promoteHold: ConnectHold?

    func promote(_ candidate: SkyStudioConnectCandidate, item: KeychainSecret.Content,
                 access: KeychainSecret.Access) async -> SkyStudioConnectPromote {
        if busyReads > 0 { promotedWhileBusy = true }
        promoted.append((candidate.key, candidate.dailyBefore, access))
        script.note("promote \(candidate.key) \(access == .silent ? "silent" : "interactive")")
        if let promoteHold { await Task.detached { promoteHold.wait() }.value }
        if !promotes.isEmpty { return promotes.removeFirst() }
        guard daily.key == candidate.key || daily.content == candidate.dailyBeforeContent else { return .stale }
        daily.key = candidate.key
        daily.origin = .origin(.connect)
        let left = promoteLeavesCandidate || self.candidate.remove(item) != .removed
        return .promoted(candidateLeft: left)
    }

    func connectionEnded() async {
        ended += 1
    }

    /// The key an older Disconnect could not delete (still in the daily item, marked), and what its deletes answer (then removed).
    var deadKey: String?
    var deadKeyAnswers: [KeychainSecret.RemoveResult] = []
    private(set) var deadKeyAsks: [KeychainSecret.Access] = []

    func removeDeadKey(_ access: KeychainSecret.Access) async -> KeychainSecret.RemoveResult {
        guard let deadKey else { return .removed }
        deadKeyAsks.append(access)
        let answer = deadKeyAnswers.isEmpty ? .removed : deadKeyAnswers.removeFirst()
        script.note("dead key \(access == .silent ? "silent" : "interactive") \(answer == .removed ? "removed" : "refused")")
        guard answer == .removed else { return answer }
        if daily.key == deadKey { daily.key = nil }
        self.deadKey = nil
        return .removed
    }

    /// A paste in Settings (outside the runner): the daily key replaced.
    func paste(_ key: String) {
        daily.key = key
        daily.origin = .origin(.paste)
    }

    /// Every delete asked: the content it named and the key's mark.
    private(set) var removals: [(expected: KeychainSecret.Content?, mark: String?)] = []

    func removeStoredKey(expected: KeychainSecret.Content?, mark: String?) async -> SkyStudioConnectRemove {
        if busyReads > 0 { removedWhileBusy = true }
        removals.append((expected, mark))
        guard let expected else { return .refused(-25308) }   // never deleted unverified
        guard daily.content == expected else { return .superseded }   // a key stored since: untouched
        if case .refused = removeAnswer { return removeAnswer }
        removed += 1
        script.note("daily key removed")
        daily.key = nil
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

/// Waits until `predicate` holds. The longest of these is about 450 simulated polls, more than 5 s on a busy runner (2026-12-19), so the
/// limit is only for a wait that would never end.
@MainActor
func connectEventually(_ seconds: Double = 30, _ predicate: () -> Bool) async -> Bool {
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
    let account = ConnectFakeAccount(script: script, candidate: fakes.candidate, daily: fakes.daily)
    return (SkyStudioConnect(account: account, services: fakes.services()), fakes, account)
}

/// A candidate as the item would hold it, for launch and leftover checks: its attempt began while the daily key was the old one.
func connectCandidate(confirmBy: Date = moment(600), attempt: String = "left-from-before",
                      dailyBefore: String = KeychainSecret.digest(connectDailyKey)) -> SkyStudioConnectCandidate {
    SkyStudioConnectCandidate(key: connectKey, requestID: connectRequestID, codeVerifier: connectVerifier, attempt: attempt,
                              machineHash: connectMachine, confirmBy: confirmBy, dailyBefore: dailyBefore)
}
