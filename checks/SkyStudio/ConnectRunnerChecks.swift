import Foundation

// One-click «Connect Sky Studio» (CONNECT0 Revision 1 §7.2): the Settings runner end to end on the fake Sky Studio with a fake
// account and fake services (ConnectFakes): the happy path, every ending, Cancel, a superseded attempt's late key, the keychain
// refusing or asking, the confirm asked again, the wait's offline line and deadline, slow_down, Disconnect, the launch's
// confirm. The install credential is in ConnectInstallChecks. No network, no keychain, no browser.

@MainActor
private func makeRunner(_ script: ConnectScript) -> (SkyStudioConnect, ConnectFakes, ConnectFakeAccount) {
    SkyStudioStub.reset { script.reply($0) }
    let fakes = ConnectFakes(), account = ConnectFakeAccount(script: script)
    return (SkyStudioConnect(account: account, services: fakes.services()), fakes, account)
}

@MainActor
func runConnectRunnerChecks() async {
    await connectHappyPath()
    await connectEndings()
    await connectCancelMidFlow()
    await connectSuperseded()
    await connectKeychainAnswers()
    await connectConfirmAgain()
    await connectWaitEdges()
    await runConnectDisconnectChecks()
}

@MainActor
private func connectHappyPath() async {
    let script = ConnectScript(polls: [connectPending])
    let (runner, fakes, account) = makeRunner(script)
    defer { fakes.scratch.remove() }
    runner.connect()
    let waited = await connectEventually { if case .waiting = runner.phase { return true }; return false }
    check(waited && runner.phase == .waiting(.init(code: "482 913", minutes: 10, offline: false)), "waiting shows the code 482 913: \(runner.phase)")
    checkEqual(fakes.opened.map(\.absoluteString), ["http://127.0.0.1:9/app/skycut/connect#\(connectRequestID)"],
               "the browser opened once, at exactly this request's address")
    runner.openBrowserAgain()
    checkEqual(fakes.opened.count, 2, "Open the Browser Again opens the same address")
    checkEqual(fakes.opened.last, fakes.opened.first, "and only that address")
    script.setPolls([connectPending, connectApproved()])
    let connected = await connectEventually { account.connectedKey == connectKey && runner.phase == .idle }
    check(connected && runner.outcome == nil && runner.keyOrigin == .connect, "the key is stored, confirmed, adopted: \(runner.phase)")
    checkEqual(account.writes.map(\.access), [.silent], "the key was written silently (no dialog while the user is in the browser)")
    let log = script.log
    if let stored = log.firstIndex(of: "store \(connectKey)"), let confirmed = log.firstIndex(of: "connect/confirm Bearer \(connectKey)") {
        check(stored < confirmed, "stored first, then confirmed with the new key")
    } else { check(false, "the key was stored and confirmed: \(log)") }
    checkEqual(fakes.scratch.defaults.string(forKey: SkyStudioConnect.confirmedKey), SkyStudioConnectFlow.keyMark(connectKey),
               "the confirmed mark is the key's SHA-256")
    let defaults = fakes.scratch.defaults.dictionaryRepresentation().values.map { "\($0)" }.joined()
    check(!defaults.contains(connectKey), "UserDefaults never holds the key")
    for seen in SkyStudioStub.log {
        check(!seen.url.contains("sk-"), "no address carries a key: \(seen.url)")
        if seen.url.hasSuffix("/connect/start") || seen.url.hasSuffix("/connect/poll") {
            check(seen.headers["Authorization"] == nil, "start and poll send no key")
        }
    }
    let start = SkyStudioStub.log.first { $0.url.hasSuffix("/connect/start") }.map { connectJSON($0.body) } ?? [:]
    checkEqual(start["install_proof"] as? String, "I" + String(repeating: "p", count: 42), "start carries the install credential")
    checkEqual(fakes.proofsAsked, 1, "the credential is read once per attempt")
    let challenge = start["code_challenge"] as? String ?? ""
    let verifier = SkyStudioStub.log.first { $0.url.hasSuffix("/connect/poll") }.map { connectJSON($0.body)["code_verifier"] as? String ?? "" } ?? ""
    checkEqual(SkyStudioConnectFlow.challenge(for: verifier), challenge, "poll proves the verifier behind start's challenge")
}

@MainActor
private func connectEndings() async {
    let endings: [(String, ConnectScript, SkyStudioConnectOutcome, Bool)] = [
        ("expired", ConnectScript(polls: [connectRefusal(410, "connect_expired")]), .expired, false),
        ("denied", ConnectScript(polls: [connectRefusal(403, "connect_denied")]), .denied, false),
        ("wrong code ×5", ConnectScript(polls: [connectRefusal(403, "connect_locked")]), .locked, false),
        ("10 keys", ConnectScript(polls: [connectRefusal(409, "too_many_keys", #", "limit": 10"#)]), .tooManyKeys(10), false),
        ("a lost answer", ConnectScript(polls: [.failure(.networkConnectionLost), connectRefusal(409, "connect_used")]), .didNotFinish, true),
        ("old server 401", ConnectScript(start: connectRefusal(401, "invalid_key")), .unavailable, false),
        ("old server 404", ConnectScript(start: .http(404, "<html>Not found</html>")), .unavailable, false),
        ("too many tries", ConnectScript(start: connectRefusal(429, "too_many_attempts", #", "retry_after": 300"#)), .tooManyTries(minutes: 5), false),
        ("offline at start", ConnectScript(start: .failure(.notConnectedToInternet)), .offline, false),
        ("another address", ConnectScript(start: connectStartReply(connectRequestID, address: "https://evil.example/app/skycut/connect#\(connectRequestID)")),
         .didNotFinish, true)
    ]
    for (name, script, outcome, cancels) in endings {
        let (runner, fakes, account) = makeRunner(script)
        runner.connect()
        let ended = await connectEventually { runner.phase == .idle && runner.outcome != nil }
        check(ended && runner.outcome == outcome, "\(name): \(String(describing: runner.outcome)), expected \(outcome)")
        check(account.writes.isEmpty, "\(name): nothing stored")
        let cancelled = script.log.contains { $0.hasPrefix("connect/cancel") }
        check(cancelled == cancels, "\(name): cancel \(cancels ? "revokes what may have been delivered" : "not needed") (\(script.log))")
        checkEqual(runner.pasteOpen, outcome == .unavailable, "\(name): the paste field opens only when Connect is not available")
        if name == "another address" { check(fakes.opened.isEmpty, "an address that is not exactly this request's is never opened") }
        fakes.scratch.remove()
    }
    let refused = ConnectScript()
    let (runner, fakes, _) = makeRunner(refused)
    fakes.proof = .refused(-25308)
    runner.connect()
    let ended = await connectEventually { runner.outcome != nil }
    check(ended && runner.outcome == .keychainRefused(-25308) && SkyStudioStub.log.isEmpty, "no install credential: nothing is sent")
    fakes.scratch.remove()
}

@MainActor
private func connectCancelMidFlow() async {
    let script = ConnectScript(polls: [connectPending])
    let (runner, fakes, account) = makeRunner(script)
    defer { fakes.scratch.remove() }
    runner.connect()
    _ = await connectEventually { script.polls >= 2 }
    runner.cancel()
    check(runner.phase == .idle && runner.outcome == nil, "Cancel: back to Connect, no line")
    script.setPolls([connectApproved()])
    let cancelled = await connectEventually { script.log.contains("connect/cancel \(connectRequestID)") }
    check(cancelled, "Cancel cancels the request in Sky Studio (a delivered key is revoked there)")
    try? await Task.sleep(for: .milliseconds(150))
    check(account.writes.isEmpty && account.connectedKey == nil, "after Cancel nothing is stored, whatever a poll still on its way says")
}

/// A poll of attempt A answers with a key after the user cancelled and started attempt B: A's key is never stored, only
/// cancelled (which revokes it); B connects with its own key.
@MainActor
private func connectSuperseded() async {
    let first = "A" + String(repeating: "a", count: 42), second = "B" + String(repeating: "b", count: 42)
    let late = "sk-" + String(repeating: "L", count: 43)
    let script = ConnectScript(ids: [first, second], polls: [connectApproved(late), connectApproved()])
    let (runner, fakes, account) = makeRunner(script)
    defer { fakes.scratch.remove() }
    script.onPoll = { number in
        guard number == 1 else { return }
        DispatchQueue.main.sync { MainActor.assumeIsolated { runner.cancel(); runner.connect() } }
    }
    runner.connect()
    let connected = await connectEventually { account.connectedKey == connectKey }
    check(connected, "the newer attempt connects with its own key")
    check(!account.writes.contains { $0.key == late }, "a superseded attempt's late key is never stored")
    check(script.log.filter { $0 == "connect/cancel \(first)" }.count >= 2, "the late key's request is cancelled after its answer (revoked): \(script.log)")
    check(!script.log.contains("connect/confirm Bearer \(late)"), "and never confirmed")
}

@MainActor
private func connectKeychainAnswers() async {
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = makeRunner(script)
        account.saves = [.failed(-25293)]
        runner.connect()
        let ended = await connectEventually { runner.outcome != nil }
        check(ended && runner.outcome == .keychainRefused(-25293), "the keychain refused: the line with its status")
        check(script.log.contains("connect/cancel \(connectRequestID)") && account.connectedKey == nil, "and the delivered key is cancelled")
        check(!script.log.contains { $0.hasPrefix("connect/confirm") }, "never confirmed")
        fakes.scratch.remove()
    }
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = makeRunner(script)
        account.saves = [.needsPermission]
        fakes.holdingLong = true
        runner.connect()
        let asking = await connectEventually { runner.phase == .needsPermission }
        check(asking && account.connectedKey == nil, "the keychain asks: Allow… (the key waits in memory)")
        runner.allowSavingKey()
        let connected = await connectEventually { account.connectedKey == connectKey && runner.phase == .idle }
        check(connected, "Allow… writes it (the user's click), then confirms")
        checkEqual(account.writes.map(\.access), [.silent, .interactive], "silent first; interactive only from Allow…")
        fakes.holdingLong = false
        try? await Task.sleep(for: .milliseconds(50))
        check(runner.outcome == nil && account.connectedKey == connectKey, "the end of the window changes nothing once connected")
        fakes.scratch.remove()
    }
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = makeRunner(script)
        account.saves = [.needsPermission]
        runner.connect()
        let dropped = await connectEventually { runner.outcome == .didNotFinish }
        check(dropped && runner.phase == .idle, "never allowed: when the confirm window ends the key is dropped")
        check(script.log.contains("connect/cancel \(connectRequestID)"), "and cancelled (revoked)")
        fakes.scratch.remove()
    }
}

@MainActor
private func connectConfirmAgain() async {
    let busy = connectRefusal(503, "unavailable")
    let cases: [(String, [SkyStudioStub.Reply], SkyStudioConnectOutcome?, Int)] = [
        ("503, 503, 200", [busy, busy, .http(200, #"{"confirmed": true, "revoked": 1}"#)], nil, 3),
        ("offline three times", [.failure(.notConnectedToInternet)], .offline, 3),
        ("410: revoked before the confirm", [connectRefusal(410, "connect_expired")], .didNotFinish, 1)
    ]
    for (name, confirms, outcome, asked) in cases {
        let script = ConnectScript(confirms: confirms)
        let (runner, fakes, account) = makeRunner(script)
        runner.connect()
        let ended = await connectEventually { runner.phase == .idle && (runner.outcome != nil || account.connectedKey != nil) }
        check(ended && runner.outcome == outcome, "confirm \(name): \(String(describing: runner.outcome))")
        checkEqual(script.log.filter { $0.hasPrefix("connect/confirm") }.count, asked, "confirm \(name): asked \(asked) times")
        checkEqual(account.connectedKey != nil, outcome == nil, "confirm \(name): connected only when confirmed")
        checkEqual(fakes.pauses.suffix(asked - 1 > 0 ? asked - 1 : 0).map { $0 }, Array([2.0, 4.0].prefix(asked - 1)),
                   "confirm \(name): asked again after 2 s, then 4 s")
        fakes.scratch.remove()
    }
}

@MainActor
private func connectWaitEdges() async {
    do {
        let lost = SkyStudioStub.Reply.failure(.timedOut)
        let script = ConnectScript(polls: [lost, lost, lost, connectPending])
        let (runner, fakes, _) = makeRunner(script)
        runner.connect()
        let offline = await connectEventually { if case .waiting(let waiting) = runner.phase { return waiting.offline }; return false }
        check(offline, "three polls without an answer: the quiet no-connection line (still waiting)")
        let back = await connectEventually { if case .waiting(let waiting) = runner.phase { return !waiting.offline }; return false }
        check(back, "an answer clears it")
        runner.cancel()
        fakes.scratch.remove()
    }
    for (name, last, outcome) in [("unreachable to the end", SkyStudioStub.Reply.failure(.timedOut), SkyStudioConnectOutcome.offline),
                                  ("pending past the deadline", .http(200, #"{"status": "pending", "interval": 2}"#), .expired)] {
        let script = ConnectScript(polls: [last])
        let (runner, fakes, _) = makeRunner(script)
        runner.connect()
        let ended = await connectEventually { runner.outcome != nil }
        check(ended && runner.outcome == outcome, "\(name): \(String(describing: runner.outcome))")
        check(fakes.now.timeIntervalSince(moment()) > 600 + 120, "\(name): kept trying until the deadline + the pickup grace")
        check(script.log.last == "connect/cancel \(connectRequestID)", "\(name): a last poll, then cancel")
        fakes.scratch.remove()
    }
    let script = ConnectScript(polls: [connectRefusal(429, "slow_down"), connectRefusal(429, "slow_down"), connectRefusal(410, "connect_expired")])
    let (runner, fakes, _) = makeRunner(script)
    runner.connect()
    _ = await connectEventually { runner.outcome != nil }
    checkEqual(Array(fakes.pauses.prefix(3)), [2, 4, 6], "slow_down: the next poll waits 2 s longer each time")
    fakes.scratch.remove()
}
