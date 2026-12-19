import Foundation

// One-click «Connect Sky Studio» (CONNECT0 Revision 2 §5, §7.2): resolving a candidate on the fakes (ConnectFakes). Every confirm
// answer (now, `repeat`, connect_revoked, expired / cancelled / denied / locked / too_many_keys / not_found, 426, 503 and the network
// asked again with backoff, "Not sure yet" after 3 tries and its later resolution when Settings opens); a 426 after a commit whose
// answer was lost (the cancel's answer decides: promoted, or kept until it answers; never deleted on the 426); Cancel while finishing
// (cancelled, too late → promote, no answer → "Not sure yet" with the intent recorded first); the promote's answers (Allow…, a
// refusal that keeps the candidate, stale → key/revoke); a candidate left from before at launch (confirm, cancel, disconnect recorded
// for it, a read that needs Allow…) and at the next Connect click (confirmed → Connected with no new attempt; ended → a new attempt;
// no answer → the offline line). No network, no keychain.

@MainActor
func runConnectCandidateChecks() async {
    await confirmAnswers()
    await upgradeAfterLostCommit()
    await confirmAskedAgain()
    await cancelWhileFinishing()
    await promoteAnswers()
    await leftoverAtLaunch()
    await leftoverAtConnect()
}

/// A runner whose attempt reaches the candidate and its first confirm answer from `confirms`.
@MainActor
private func finished(_ confirms: [SkyStudioStub.Reply], cancels: [SkyStudioStub.Reply]? = nil) async
    -> (SkyStudioConnect, ConnectFakes, ConnectFakeAccount, ConnectScript) {
    let script = cancels.map { ConnectScript(confirms: confirms, cancels: $0) } ?? ConnectScript(confirms: confirms)
    let (runner, fakes, account) = await makeConnectRunner(script)
    runner.connect()
    return (runner, fakes, account, script)
}

@MainActor
private func confirmAnswers() async {
    let ends: [(String, SkyStudioStub.Reply, SkyStudioConnectOutcome?, Bool, Bool)] = [
        // name, the confirm answer, the line, promoted, connection ended
        ("committed now", connectConfirmed, nil, true, false),
        ("committed earlier (repeat)", .http(200, #"{"confirmed": true, "repeat": true}"#), nil, true, false),
        ("revoked since", connectRefusal(410, "connect_revoked"), .connectionEnded, false, true),
        ("past the confirm window", connectRefusal(410, "connect_expired"), .expired, false, false),
        ("cancelled", connectRefusal(410, "connect_cancelled"), .didNotFinish, false, false),
        ("denied", connectRefusal(403, "connect_denied"), .denied, false, false),
        ("locked", connectRefusal(403, "connect_locked"), .locked, false, false),
        ("10 keys at activation", connectRefusal(409, "too_many_keys", #", "limit": 10"#), .tooManyKeys(10), false, false),
        ("not found", connectRefusal(404, "not_found"), .didNotFinish, false, false),
        ("a newer SkyCut needed", connectRefusal(426, "upgrade_required"), .updateRequired("Sky Studio says upgrade_required.", nil), false, false)
    ]
    for (name, answer, line, promotes, ends) in ends {
        let (runner, fakes, account, script) = await finished([answer])
        // The line shows before the item is deleted (a resolved attempt's item is garbage from then on): the wait ends with both.
        let done = await connectEventually {
            runner.phase == .idle && (runner.outcome != nil || !account.promoted.isEmpty) && fakes.candidate.stored == nil
        }
        check(done && runner.outcome == line, "confirm \(name): \(String(describing: runner.outcome))")
        checkEqual(account.promoted.isEmpty, !promotes, "confirm \(name): promoted only when committed")
        checkEqual(account.committedKey, promotes ? connectKey : connectDailyKey, "confirm \(name): the old connection untouched unless promoted")
        check(fakes.candidate.stored == nil, "confirm \(name): the candidate item is gone either way")
        checkEqual(account.ended, ends ? 1 : 0, "confirm \(name): the daily key's generation ends only when the commit was revoked since")
        if name == "a newer SkyCut needed" { check(script.count("connect/cancel") == 1, "426: cancel (exempt), the old key kept") }
    }
}

/// The first confirm committed (the old key revoked) but its answer was lost, then the minimum version went up: the retry gets 426
/// (Codex on Sky Studio #293, finding 1). The candidate is never deleted on the 426 alone: the intent turns to cancel, written before
/// the cancel is sent, and the cancel's answer decides — too late (committed) → promoted; no answer → kept, then promoted when the
/// cancel answers. (cancelled → deleted with the update line: the table above.)
@MainActor
private func upgradeAfterLostCommit() async {
    let lost = SkyStudioStub.Reply.failure(.timedOut)
    let newer = connectRefusal(426, "upgrade_required")
    let tooLate = SkyStudioStub.Reply.http(200, #"{"cancelled": false, "status": "confirmed"}"#)
    do {
        let (runner, fakes, account, script) = await finished([lost, newer], cancels: [tooLate])
        let promoted = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(promoted && fakes.candidate.stored == nil && script.count("connect/confirm") == 2,
              "committed, answer lost, then 426: the cancel says committed, so the key is promoted, never deleted: \(script.log)")
        let wrote = script.log.firstIndex { $0.hasPrefix("intent cancel") }
        let sent = script.log.firstIndex { $0.hasPrefix("connect/cancel") }
        check(wrote != nil && sent != nil && wrote! < sent!, "426: cancel is recorded before the cancel is sent: \(script.log)")
    }
    do {
        let (runner, fakes, account, script) = await finished([lost, newer], cancels: [lost])
        let kept = await connectEventually { script.count("connect/cancel") >= 3 && runner.notSure && runner.phase == .idle }
        let attempt = fakes.candidate.stored?.attempt ?? ""
        check(kept && fakes.intents.intent(for: attempt) == .cancel && fakes.candidate.deletes == 0 && account.promoted.isEmpty,
              "426 and no answer to the cancel: the candidate kept, cancel recorded for it, Not sure yet, nothing deleted")
        checkEqual(account.committedKey, connectDailyKey, "426 and no answer: the old key is not touched either")
        checkEqual(runner.outcome, .updateRequired("Sky Studio says upgrade_required.", nil), "426 and no answer: the update line meanwhile")
        script.setCancels([tooLate])
        runner.settingsOpened()
        let promoted = await connectEventually { account.committedKey == connectKey && fakes.candidate.stored == nil }
        check(promoted && !runner.notSure, "the cancel answers later that it was committed: promoted")
    }
}

@MainActor
private func confirmAskedAgain() async {
    do {
        let busy = connectRefusal(503, "retry_later", #", "retry_after": 2"#)
        let (runner, fakes, account, script) = await finished([busy, .failure(.timedOut), connectConfirmed])
        let connected = await connectEventually { account.committedKey == connectKey }
        check(connected && script.count("connect/confirm") == 3 && !runner.notSure, "503 and the network: the same candidate asked again, then promoted")
        checkEqual(Array(fakes.pauses.dropFirst()).prefix(2).map { $0 }, [2, 4], "asked again after 2 s, then 4 s")
    }
    let (runner, _, account, script) = await finished([.failure(.notConnectedToInternet)])
    let unsure = await connectEventually { runner.notSure && runner.phase == .idle }
    check(unsure && account.promoted.isEmpty, "3 tries without an answer: Not sure yet, the layout back to Connect, nothing promoted")
    check(account.committedKey == connectDailyKey, "the old connection keeps working meanwhile")
    script.setConfirms([.http(200, #"{"confirmed": true, "repeat": true}"#)])
    runner.settingsOpened()
    let resolved = await connectEventually { account.committedKey == connectKey && !runner.notSure }
    check(resolved, "Settings opening asks again at once: a late repeat promotes")
}

@MainActor
private func cancelWhileFinishing() async {
    let lost = SkyStudioStub.Reply.failure(.timedOut)
    let cases: [(String, SkyStudioStub.Reply, Bool, Bool)] = [
        ("cancelled", .http(200, #"{"cancelled": true, "status": "cancelled"}"#), false, false),
        ("too late: confirmed", .http(200, #"{"cancelled": false, "status": "confirmed"}"#), true, false),
        ("no answer", lost, false, true)
    ]
    for (name, cancel, promotes, unsure) in cases {
        let (runner, fakes, account, script) = await finished([lost], cancels: [cancel])
        _ = await connectEventually { runner.phase == .finishing && script.count("connect/confirm") >= 1 }
        check(runner.phase == .finishing, "Cancel while finishing \(name): it was finishing")
        runner.cancel()
        check(runner.phase == .idle, "Cancel while finishing \(name): the layout back at once")
        // Without an answer, Not sure yet comes once the third cancel's failure was handled (not when it was sent); with one, the
        // wait ends once its answer was acted on (the item gone), not when the cancel was sent.
        let done = await connectEventually {
            script.count("connect/cancel") >= (unsure ? 3 : 1) && promotes == !account.promoted.isEmpty && (!unsure || runner.notSure)
                && (unsure || fakes.candidate.stored == nil)
        }
        check(done, "Cancel while finishing \(name): \(script.log)")
        check(script.log.contains("connect/cancel \(connectRequestID) Bearer \(connectKey)"),
              "Cancel while finishing \(name): the cancel carries the candidate as its Bearer (never the daily key)")
        checkEqual(account.committedKey, promotes ? connectKey : connectDailyKey, "Cancel while finishing \(name): promoted only when it was too late")
        checkEqual(runner.notSure, unsure, "Cancel while finishing \(name): Not sure yet only without an answer")
        if unsure {
            check(fakes.intents.intent(for: fakes.candidate.stored?.attempt ?? "") == .cancel, "no answer: cancel stays recorded for later")
            let first = script.log.firstIndex { $0.hasPrefix("intent cancel") }, cancelAt = script.log.firstIndex { $0.hasPrefix("connect/cancel") }
            check(first != nil && cancelAt != nil && first! < cancelAt!, "cancel is recorded before the cancel is sent")
        } else {
            check(fakes.candidate.stored == nil, "Cancel while finishing \(name): the candidate item is gone")
        }
    }
}

@MainActor
private func promoteAnswers() async {
    do {
        let (runner, fakes, account, _) = await finished([connectConfirmed])
        account.promotes = [.needsPermission]
        _ = account   // the first promote asks
        let asking = await connectEventually { runner.phase == .needsPermission(.promote) }
        check(asking && fakes.candidate.stored != nil, "a promote the keychain asks about: Allow…, the candidate kept")
        runner.allowSavingKey()
        let connected = await connectEventually { account.committedKey == connectKey }
        check(connected && account.promoted.last?.access == .interactive, "Allow… promotes interactively")
    }
    do {
        let (runner, fakes, account, _) = await finished([connectConfirmed])
        account.promotes = [.failed(-25293)]
        let refused = await connectEventually { runner.outcome == .keychainRefused(-25293) }
        check(refused && fakes.candidate.stored != nil && account.committedKey == connectDailyKey,
              "a promote the keychain refuses keeps the candidate (it holds the confirmed key) for the next launch")
    }
    do {
        let (runner, fakes, account, script) = await finished([connectConfirmed])
        account.promotes = [.stale]
        let revoked = await connectEventually { script.log.contains("key/revoke  Bearer \(connectKey)") && fakes.candidate.stored == nil }
        check(revoked && runner.phase == .idle && account.committedKey == connectDailyKey,
              "a stale promote (superseded by a Disconnect or a paste): key/revoke with that key, the item deleted")
    }
}

@MainActor
private func leftoverAtLaunch() async {
    let cases: [(String, SkyStudioConnectIntent, SkyStudioStub.Reply, SkyStudioStub.Reply, Bool, Bool)] = [
        // name, intent, confirm answer, cancel answer, promoted, revoked
        ("confirm, committed", .confirm, .http(200, #"{"confirmed": true, "repeat": true}"#), .http(200, "{}"), true, false),
        ("confirm, never committed", .confirm, connectRefusal(410, "connect_expired"), .http(200, "{}"), false, false),
        ("cancel, ended", .cancel, connectConfirmed, .http(200, #"{"cancelled": true, "status": "cancelled"}"#), false, false),
        ("cancel, too late", .cancel, connectConfirmed, .http(200, #"{"cancelled": false, "status": "confirmed"}"#), true, false),
        ("disconnect, too late", .disconnect, connectConfirmed, .http(200, #"{"cancelled": false, "status": "confirmed"}"#), false, true)
    ]
    for (name, intent, confirm, cancel, promotes, revokes) in cases {
        let script = ConnectScript(confirms: [confirm], cancels: [cancel])
        let (runner, fakes, account) = await makeConnectRunner(script)
        let leftover = connectCandidate()
        fakes.candidate.stored = leftover
        switch intent {
        case .cancel: fakes.intents.record(leftover.attempt, .cancel)
        case .disconnect: fakes.intents.record(leftover.attempt, .disconnect)
        case .confirm, .done: break
        }
        await runner.resolveAfterLaunch()
        let done = await connectEventually { fakes.candidate.stored == nil }
        check(done, "launch, \(name): resolved by its intent (\(script.log))")
        checkEqual(script.count("connect/confirm") > 0, intent == .confirm, "launch, \(name): confirm only for the confirm intent")
        checkEqual(!account.promoted.isEmpty, promotes, "launch, \(name): promoted")
        checkEqual(script.log.contains("key/revoke  Bearer \(connectKey)"), revokes, "launch, \(name): revoked")
        check(script.count("connect/start") == 0 && fakes.opened.isEmpty, "launch, \(name): nothing started, nothing opened")
    }
    let script = ConnectScript(confirms: [connectConfirmed])
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate()
    fakes.candidate.answerSilentRead(.needsPermission)
    await runner.resolveAfterLaunch()
    check(runner.candidateNeedsPermission && runner.notSure && script.log.isEmpty, "launch: a candidate the keychain will not give silently waits for Allow…")
    runner.allowReadingCandidate()
    let connected = await connectEventually { account.committedKey == connectKey }
    check(connected && !runner.candidateNeedsPermission, "Allow… reads it and it is resolved")
}

@MainActor
private func leftoverAtConnect() async {
    do {
        let script = ConnectScript(polls: [connectPending], confirms: [.http(200, #"{"confirmed": true, "repeat": true}"#)])
        let (runner, fakes, account) = await makeConnectRunner(script)
        fakes.candidate.stored = connectCandidate()
        runner.connect()
        let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(connected && script.count("connect/start") == 0, "Connect with a committed leftover: Connected, no new attempt")
    }
    do {
        let script = ConnectScript(polls: [connectPending], confirms: [connectRefusal(410, "connect_expired")])
        let (runner, fakes, _) = await makeConnectRunner(script)
        fakes.candidate.stored = connectCandidate()
        runner.connect()
        let waiting = await connectEventually { if case .waiting = runner.phase { return true }; return false }
        check(waiting && fakes.candidate.stored == nil && script.count("connect/start") == 1 && runner.outcome == nil,
              "Connect with a leftover that never committed: deleted, then the new attempt starts")
        runner.cancel()
    }
    let script = ConnectScript(polls: [connectPending], confirms: [.failure(.notConnectedToInternet)])
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate()
    runner.connect()
    let offline = await connectEventually { runner.outcome == .offline }
    check(offline && runner.notSure && script.count("connect/start") == 0 && fakes.candidate.stored != nil && account.promoted.isEmpty,
          "Connect with a leftover Sky Studio does not answer about: the offline line, nothing changes")
}
