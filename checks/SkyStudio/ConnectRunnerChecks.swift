import Foundation

// One-click «Connect Sky Studio» (CONNECT0 Revision 2 §7.2): the Settings runner's attempt on the fake Sky Studio with a fake account,
// a fake candidate item and fake services (ConnectFakes): the happy path and its order (candidate stored, never the daily key, then
// confirmed with the candidate's own Bearer and the request's verifier, then promoted), every ending of the wait with or without a
// cancel, Cancel while waiting, a superseded attempt's late key, the keychain refusing or asking for the candidate, the wait's
// offline line, deadlines with and without an Allow extension, slow_down and retry_after; what AI calls see while it runs (the
// activity it reports to the account: FREE1 round 5) and the account work a promote or a delete waits out. The candidate's resolution is in
// ConnectCandidateChecks; Disconnect and the install proof in ConnectInstallChecks. No network, no keychain, no browser.

@MainActor
func runConnectRunnerChecks() async {
    await connectHappyPath()
    await connectEndings()
    await connectCancelWaiting()
    await connectSuperseded()
    await connectCandidateWrites()
    await connectWaitEdges()
    await connectActivityAndBusy()
    await runConnectCandidateChecks()
    await runConnectDisconnectChecks()
    await runConnectLeftoverChecks()
    await runConnectRaceChecks()
}

@MainActor
private func connectHappyPath() async {
    let script = ConnectScript(polls: [connectPending])
    let (runner, fakes, account) = await makeConnectRunner(script)
    runner.connect()
    let waited = await connectEventually { if case .waiting = runner.phase { return true }; return false }
    check(waited && runner.phase == .waiting(.init(code: "048 213", minutes: 10, offline: false)), "waiting shows 048 213 (leading zero kept): \(runner.phase)")
    checkEqual(fakes.opened.map(\.absoluteString), ["http://127.0.0.1:9/app/skycut/connect#\(connectRequestID)"],
               "the browser opened once, at exactly this request's address")
    runner.openBrowserAgain()
    check(fakes.opened.count == 2 && fakes.opened.last == fakes.opened.first, "Open the Browser Again opens the same address only")
    script.setPolls([connectPending, connectApproved()])
    let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
    check(connected && runner.outcome == nil && runner.keyOrigin == .origin(.connect) && !runner.notSure, "promoted and connected: \(runner.phase)")
    let candidate = fakes.candidate.writes.first?.0
    check(candidate?.key == connectKey && candidate?.requestID == connectRequestID && candidate?.machineHash == connectMachine
          && candidate?.dailyBefore == KeychainSecret.digest(connectDailyKey) && fakes.candidate.writes.first?.1 == .silent,
          "the candidate went into its own item, silently, with its request, verifier and what the daily key held at the start")
    checkEqual(fakes.dailyContentReads, [.silent], "the start reads what the daily key holds, silently (it could)")
    check(candidate.map { $0.confirmBy.timeIntervalSince(moment()) > 500 } == true, "its local confirm deadline comes from confirm_within")
    let log = script.log
    let stored = log.firstIndex { $0.hasPrefix("candidate stored") }, confirmed = log.firstIndex { $0.hasPrefix("connect/confirm") }
    let promotedAt = log.firstIndex { $0.hasPrefix("promote ") }
    check(stored != nil && confirmed != nil && promotedAt != nil && stored! < confirmed! && confirmed! < promotedAt!,
          "the order is candidate stored → confirmed → promoted: \(log)")
    checkEqual(log.first { $0.hasPrefix("connect/confirm") }, "connect/confirm \(connectRequestID) Bearer \(connectKey)",
               "confirm sends the candidate as its Bearer and the request in its body")
    checkEqual(account.promoted.first?.dailyBefore, KeychainSecret.digest(connectDailyKey),
               "promote expects what the daily key held when the attempt began")
    checkEqual(account.promoted.first?.access, .silent, "promote is silent (no dialog while the user is in the browser)")
    check(fakes.candidate.stored == nil, "the candidate item is gone after the promote")
    for seen in SkyStudioStub.log {
        check(!seen.url.contains("sk-"), "no address carries a key: \(seen.url)")
        if seen.url.hasSuffix("/connect/start") || seen.url.hasSuffix("/connect/poll") {
            check(seen.headers["Authorization"] == nil, "start and poll send no key")
        }
    }
    let confirmBody = SkyStudioStub.log.first { $0.url.hasSuffix("/connect/confirm") }.map { connectJSON($0.body) } ?? [:]
    let start = SkyStudioStub.log.first { $0.url.hasSuffix("/connect/start") }.map { connectJSON($0.body) } ?? [:]
    checkEqual(SkyStudioConnectFlow.challenge(for: confirmBody["code_verifier"] as? String ?? ""), start["code_challenge"] as? String,
               "confirm proves the verifier behind start's challenge")
    checkEqual(start["install_proof"] as? String, "I" + String(repeating: "p", count: 42), "start carries the install proof")
    checkEqual(fakes.proofsAsked, 1, "the proof is read once per attempt")
    let defaults = UserDefaults.standard.dictionaryRepresentation().values.map { "\($0)" }.joined()
    check(!defaults.contains(connectKey) && !defaults.contains(connectVerifier), "UserDefaults never holds the key or the verifier")
}

@MainActor
private func connectEndings() async {
    let endings: [(String, ConnectScript, SkyStudioConnectOutcome, Bool)] = [
        ("expired", ConnectScript(polls: [connectRefusal(410, "connect_expired")]), .expired, false),
        ("denied", ConnectScript(polls: [connectRefusal(403, "connect_denied")]), .denied, false),
        ("wrong code ×5", ConnectScript(polls: [connectRefusal(403, "connect_locked")]), .locked, false),
        ("a lost answer", ConnectScript(polls: [.failure(.networkConnectionLost), connectRefusal(409, "connect_used")]), .didNotFinish, true),
        ("426 while waiting", ConnectScript(polls: [connectRefusal(426, "upgrade_required")]), .updateRequired("Sky Studio says upgrade_required.", nil), true),
        ("old server 401", ConnectScript(start: connectRefusal(401, "invalid_key")), .unavailable, false),
        ("old server 404", ConnectScript(start: .http(404, "<html>Not found</html>")), .unavailable, false),
        ("no Connect configured (503)", ConnectScript(start: connectRefusal(503, "connect_unavailable")), .unavailable, false),
        ("too many tries", ConnectScript(start: connectRefusal(429, "too_many_attempts", #", "retry_after": 300"#)), .tooManyTries(minutes: 5), false),
        ("entry budget", ConnectScript(start: connectRefusal(429, "rate_limited", #", "retry_after": 40"#)), .tooManyTries(minutes: 1), false),
        ("offline at start", ConnectScript(start: .failure(.notConnectedToInternet)), .offline, false),
        ("another address", ConnectScript(start: connectStartReply(connectRequestID, address: "https://evil.example/app/skycut/connect#\(connectRequestID)")),
         .didNotFinish, true)
    ]
    for (name, script, outcome, cancels) in endings {
        let (runner, fakes, account) = await makeConnectRunner(script)
        runner.connect()
        let ended = await connectEventually { runner.phase == .idle && runner.outcome != nil }
        check(ended && runner.outcome == outcome, "\(name): \(String(describing: runner.outcome)), expected \(outcome)")
        check(fakes.candidate.writes.isEmpty && account.promoted.isEmpty && account.committedKey == connectDailyKey,
              "\(name): no candidate, no promote, the old connection untouched")
        checkEqual(script.count("connect/cancel") > 0, cancels, "\(name): cancel \(cancels ? "sent" : "not needed") (\(script.log))")
        checkEqual(runner.pasteOpen, outcome == .unavailable, "\(name): the paste field opens only when Connect is not available")
        if name == "another address" { check(fakes.opened.isEmpty, "an address that is not exactly this request's is never opened") }
    }
    let script = ConnectScript()
    let (runner, fakes, _) = await makeConnectRunner(script)
    for (proof, outcome) in [(SkyStudioConnectInstall.Answer.refused(-25308), SkyStudioConnectOutcome.keychainRefused(-25308)),
                             (.slow, .didNotFinish)] {
        fakes.proof = proof
        runner.connect()
        let ended = await connectEventually { runner.phase == .idle && runner.outcome != nil }
        check(ended && runner.outcome == outcome && SkyStudioStub.log.isEmpty, "no install proof (\(proof)): nothing is sent, \(String(describing: runner.outcome))")
    }
}

@MainActor
private func connectCancelWaiting() async {
    let script = ConnectScript(polls: [connectPending])
    let (runner, fakes, account) = await makeConnectRunner(script)
    runner.connect()
    _ = await connectEventually { script.polls >= 2 }
    runner.cancel()
    check(runner.phase == .idle && runner.outcome == nil, "Cancel while waiting: back to Connect, no line")
    script.setPolls([connectApproved()])
    let cancelled = await connectEventually { script.log.contains("connect/cancel \(connectRequestID)") }
    check(cancelled, "Cancel ends the request in Sky Studio, with no Authorization (no candidate yet)")
    try? await Task.sleep(for: .milliseconds(150))
    check(fakes.candidate.writes.isEmpty && account.promoted.isEmpty, "after Cancel nothing is stored, whatever a poll on its way says")
}

/// A poll of attempt A answers with a key after the user cancelled and started attempt B: A's key is never stored, only cancelled;
/// B connects with its own key.
@MainActor
private func connectSuperseded() async {
    let first = "A" + String(repeating: "a", count: 42), second = "B" + String(repeating: "b", count: 42)
    let late = "sk-" + String(repeating: "L", count: 43)
    let script = ConnectScript(ids: [first, second], polls: [connectApproved(late), connectApproved()])
    let (runner, fakes, account) = await makeConnectRunner(script)
    script.onPoll = { number in
        guard number == 1 else { return }
        DispatchQueue.main.sync { MainActor.assumeIsolated { runner.cancel(); runner.connect() } }
    }
    runner.connect()
    let connected = await connectEventually { account.committedKey == connectKey }
    check(connected, "the newer attempt connects with its own key")
    check(!fakes.candidate.writes.contains { $0.0.key == late } && !account.promoted.contains { $0.key == late },
          "a superseded attempt's late key is never stored or promoted")
    check(script.log.contains("connect/cancel \(first)"), "Cancel while waiting: no candidate, no Authorization: \(script.log)")
    check(script.log.contains("connect/cancel \(first) Bearer \(late)"),
          "the late key's request is cancelled after its answer, the late key as its Bearer (never the daily key): \(script.log)")
    check(!script.log.contains { $0.hasPrefix("connect/confirm \(first)") }, "and never confirmed")
}

@MainActor
private func connectCandidateWrites() async {
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        fakes.candidate.answerWrites([.failed(-25293)])
        runner.connect()
        let ended = await connectEventually { runner.outcome != nil }
        check(ended && runner.outcome == .keychainRefused(-25293), "the keychain refused the candidate: the line with its status")
        check(script.log.contains("connect/cancel \(connectRequestID) Bearer \(connectKey)") && account.promoted.isEmpty
                  && script.count("connect/confirm") == 0, "and the delivered candidate is cancelled (as its Bearer), never confirmed")
    }
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        fakes.candidate.answerWrites([.needsPermission])
        fakes.holdingLong = true
        runner.connect()
        let asking = await connectEventually { runner.phase == .needsPermission(.saveCandidate) }
        check(asking && account.promoted.isEmpty, "the keychain asks before the candidate can be saved: Allow… (it waits in memory)")
        runner.allowSavingKey()
        let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(connected, "Allow… writes the candidate (the user's click), then confirms and promotes")
        checkEqual(fakes.candidate.writes.map(\.1), [.silent, .interactive], "silent first; interactive only from Allow…")
        fakes.holdingLong = false
    }
    do {
        let script = ConnectScript()
        let (runner, fakes, _) = await makeConnectRunner(script)
        fakes.candidate.answerWrites([.needsPermission])
        runner.connect()
        let dropped = await connectEventually { runner.outcome == .didNotFinish }
        check(dropped && runner.phase == .idle && script.log.contains("connect/cancel \(connectRequestID) Bearer \(connectKey)"),
              "never allowed: when the confirm window ends the candidate is given up and cancelled (as its Bearer)")
    }
}

@MainActor
private func connectWaitEdges() async {
    do {
        let lost = SkyStudioStub.Reply.failure(.timedOut)
        let script = ConnectScript(polls: [lost, lost, lost, connectPending])
        // The fourth poll's answer waits until the line was seen: between two quick polls it would show for a moment only.
        let hold = ConnectHold()
        script.onPoll = { number in if number == 4 { hold.wait() } }
        let (runner, _, _) = await makeConnectRunner(script)
        runner.connect()
        let offline = await connectEventually { if case .waiting(let waiting) = runner.phase { return waiting.offline }; return false }
        hold.release()
        check(offline, "three polls without an answer: the quiet no-connection line (still waiting)")
        let back = await connectEventually { if case .waiting(let waiting) = runner.phase { return !waiting.offline }; return false }
        check(back, "an answer clears it")
        runner.cancel()
    }
    let noAnswer = #"{"status": "pending", "interval": 2}"#
    let extended = #"{"status": "pending", "interval": 2, "expires_in": 900}"#
    let cases: [(String, [SkyStudioStub.Reply], SkyStudioConnectOutcome, ClosedRange<TimeInterval>)] = [
        ("unreachable to the end", [.failure(.timedOut)], .offline, 720...724),
        ("no Allow seen: the first deadline + 2 minutes", [.http(200, noAnswer)], .expired, 720...724),
        ("Allow seen: the latest deadline, no extra grace", [.http(200, extended), .http(200, noAnswer)], .expired, 902...906)
    ]
    for (name, polls, outcome, gaveUp) in cases {
        let script = ConnectScript(polls: polls)
        let (runner, fakes, _) = await makeConnectRunner(script)
        runner.connect()
        let ended = await connectEventually { runner.outcome != nil }
        check(ended && runner.outcome == outcome, "\(name): \(String(describing: runner.outcome))")
        let waited = fakes.now.timeIntervalSince(moment())
        check(gaveUp.contains(waited), "\(name): gave up at \(Int(waited)) s")
        check(script.log.last == "connect/cancel \(connectRequestID)", "\(name): a last poll, then cancel")
    }
    let script = ConnectScript(polls: [connectRefusal(429, "slow_down"), connectRefusal(429, "rate_limited", #", "retry_after": 7"#),
                                       connectRefusal(503, "retry_later", #", "retry_after": 2"#), connectRefusal(410, "connect_expired")])
    let (runner, fakes, _) = await makeConnectRunner(script)
    runner.connect()
    _ = await connectEventually { runner.outcome != nil }
    checkEqual(Array(fakes.pauses.prefix(4)), [2, 4, 7, 4], "slow_down adds 2 s; rate_limited and retry_later wait retry_after (quietly)")
    check(runner.outcome == .expired, "and the wait goes on to its answer")
}

/// What AI calls see (the activity the runner reports to the account for aiReadiness) and the account work in flight that a
/// promote or a delete waits out in the runner (the account itself never waits).
@MainActor
private func connectActivityAndBusy() async {
    do {
        let (runner, _, account) = await makeConnectRunner(ConnectScript())
        account.busyReads = 5
        runner.connect()
        let promoted = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(promoted && !account.promotedWhileBusy && account.busyReads == 0, "account work in flight: the promote waited it out")
        checkEqual(account.activities, [.none, .connecting, .none], "AI calls saw the Connect unsettled from the click to the promote")
    }
    do {
        let (runner, fakes, account) = await makeConnectRunner(ConnectScript())
        fakes.candidate.answerWrites([.needsPermission])
        fakes.holdingLong = true   // the confirm window does not run out while Allow… is looked at
        defer { fakes.holdingLong = false }
        runner.connect()
        let asking = await connectEventually { runner.phase == .needsPermission(.saveCandidate) }
        check(asking && account.activities.last == .needsPermission, "Allow… pending: AI calls get the keychain reason, not checking")
        runner.cancel()
        let back = await connectEventually { account.activities.last == SkyStudioConnectActivity.none }
        check(back, "Cancel: nothing left unsettled for AI calls")
    }
    do {
        let (runner, fakes, account) = await makeConnectRunner(ConnectScript())
        fakes.origin = .origin(.paste)
        account.busyReads = 5
        runner.disconnect()
        let removed = await connectEventually { account.removed == 1 && !runner.disconnecting }
        check(removed && !account.removedWhileBusy && account.busyReads == 0, "Disconnect: the delete waited out the account work in flight")
        checkEqual(Array(account.activities.suffix(2)), [.connecting, .none], "Disconnect is unsettled for AI calls while it runs")
    }
}
