import Foundation

// One-click «Connect Sky Studio», review round 2 of PR #604 (Codex CXCONNECT1R2), on the fakes (ConnectFakes):
// 1. a paste while a leftover can't be read is recorded first; once readable, the committed leftover is cancelled and revoked,
//    never promoted over the paste — and even with nothing recorded its promote is stale (the daily key no longer holds what it
//    held when the attempt began);
// 2. the user's latest action wins: a Cancel, then a Disconnect recorded while the item could not be read → revoked; a resolved
//    attempt stays resolved (done) after a Disconnect: deleted without asking anyone;
// 4. one loop per attempt: the launch, Settings opening and Connect while its confirm is on its way join it (one confirm); during
//    the promote nothing starts another; Disconnect while a confirm is on its way waits for a step of its own (its cancel), not
//    that confirm's answer; a leftover whose key the daily item already holds (its own promote) is promoted again, never revoked;
// 6. a promote that needs permission found at Connect keeps Allow… on screen, and Allow… promotes.
// Round 3 (Codex CXCONNECT1R3): 2. a paste written while Connect is still starting (here: during its read of the daily key) ends
// that attempt — no browser, its start never sent, never promoted over the paste — and a paste written before the click is
// replaced by Connect, as asked; 5. a resolved attempt's leftover whose silent delete the keychain refuses is deleted from the
// Connect click (interactively), then the attempt starts; refused there too: its line, nothing starts, a paste still records and
// the next click (allowed) starts. Round 3's findings 1, 3 and 4: ConnectHandoverChecks (scripts/check-export-profile.sh).
// No network, no keychain, nothing of the user's.

private let tooLate = SkyStudioStub.Reply.http(200, #"{"cancelled": false, "status": "confirmed"}"#)
private let pastedKey = "sk-" + String(repeating: "P", count: 43)

@MainActor
func runConnectRaceChecks() async {
    await pasteOverUnreadableLeftover()
    await promoteNeverOverAPaste()
    await latestActionWins()
    await oneLoopPerAttempt()
    await disconnectWaitsForItsOwnStep()
    await ownPromoteNeverRevoked()
    await promotePermissionStays()
    await pasteWhileStartingWins()
    await doneLeftoverFromTheClick()
}

@MainActor
private func pasteOverUnreadableLeftover() async {
    let script = ConnectScript(confirms: [connectConfirmedRepeat], cancels: [tooLate])
    let (runner, fakes, account) = await makeConnectRunner(script)
    let left = connectCandidate()
    fakes.candidate.stored = left
    fakes.candidate.answerSilentRead(.needsPermission)
    await runner.resolveAfterLaunch()
    check(runner.candidateNeedsPermission && script.log.isEmpty, "a leftover that can't be read: nothing sent, Allow… offered")
    account.paste(pastedKey)
    runner.pasteReplacedKey()   // Settings' Save Key: recorded once the keychain stored it
    checkEqual(fakes.intents.intent(for: left.attempt), .disconnect, "the paste is recorded for whatever is left, unread")
    fakes.candidate.answerSilentRead(nil)
    runner.allowReadingCandidate()
    let resolved = await connectEventually { fakes.candidate.stored == nil }
    check(resolved && account.promoted.isEmpty && account.committedKey == pastedKey && script.count("connect/confirm") == 0
              && script.log.contains("key/revoke  Bearer \(connectKey)"),
          "once readable: cancelled, too late, so revoked — never confirmed or promoted over the paste: \(script.log)")
}

/// The structural backstop: nothing recorded at all, the daily key changed since the attempt began (a paste in another build,
/// a record lost): Sky Studio confirms, the promote is refused, the key revoked, the paste stays.
@MainActor
private func promoteNeverOverAPaste() async {
    let script = ConnectScript(confirms: [connectConfirmedRepeat])
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate()
    account.paste(pastedKey)
    await runner.resolveAfterLaunch()
    let resolved = await connectEventually { fakes.candidate.stored == nil }
    check(resolved && account.committedKey == pastedKey && script.log.contains("key/revoke  Bearer \(connectKey)"),
          "a promote whose daily key changed since the attempt began is stale: revoked, never over the paste: \(script.log)")
}

@MainActor
private func latestActionWins() async {
    do {
        let lost = SkyStudioStub.Reply.failure(.timedOut)
        let script = ConnectScript(confirms: [lost], cancels: [lost])
        let (runner, fakes, account) = await makeConnectRunner(script)
        let left = connectCandidate()
        fakes.candidate.stored = left
        fakes.intents.record(left.attempt, .began)
        fakes.intents.record(left.attempt, .cancel)            // Cancel while finishing, before a restart
        fakes.candidate.answerSilentRead(.needsPermission)     // after the restart its item can't be read
        fakes.origin = .origin(.paste)
        runner.disconnect()
        _ = await connectEventually { !runner.disconnecting }
        checkEqual(fakes.intents.intent(for: left.attempt), .disconnect, "the Disconnect recorded later wins over the earlier Cancel")
        fakes.candidate.answerSilentRead(nil)
        script.setCancels([tooLate])
        runner.settingsOpened()
        let resolved = await connectEventually { fakes.candidate.stored == nil }
        check(resolved && account.promoted.isEmpty && script.log.contains("key/revoke  Bearer \(connectKey)"),
              "readable again: too late, so revoked (Disconnect), never promoted (Cancel): \(script.log)")
    }
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        let left = connectCandidate()
        fakes.candidate.stored = left
        fakes.intents.record(left.attempt, .done)   // promoted earlier; its item would not go
        fakes.origin = .origin(.paste)
        runner.disconnect()
        let gone = await connectEventually { !runner.disconnecting && fakes.candidate.stored == nil }
        check(gone && script.count("connect/confirm") == 0 && script.count("connect/cancel") == 0 && account.promoted.isEmpty,
              "a resolved attempt stays resolved after a Disconnect: its item deleted, nobody asked: \(script.log)")
    }
}

@MainActor
private func oneLoopPerAttempt() async {
    do {
        let script = ConnectScript(polls: [connectPending], confirms: [connectConfirmedRepeat])
        let hold = ConnectHold()
        script.onConfirm = { hold.wait() }
        let (runner, fakes, account) = await makeConnectRunner(script)
        fakes.candidate.stored = connectCandidate()
        await runner.resolveAfterLaunch()
        _ = await connectEventually { script.count("connect/confirm") == 1 }
        runner.settingsOpened()
        await runner.resolveAfterLaunch()
        runner.connect()
        try? await Task.sleep(for: .milliseconds(120))
        checkEqual(script.count("connect/confirm"), 1, "the launch, Settings and Connect joined the confirm on its way: one request")
        hold.release()
        let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(connected && script.count("connect/confirm") == 1 && account.promoted.count == 1 && script.count("connect/start") == 0,
              "one confirm, one promote, Connected, no new attempt: \(script.log)")
    }
    do {
        let script = ConnectScript(confirms: [connectConfirmedRepeat])
        let (runner, fakes, account) = await makeConnectRunner(script)
        fakes.candidate.stored = connectCandidate()
        let promoting = ConnectHold()
        account.promoteHold = promoting
        await runner.resolveAfterLaunch()
        _ = await connectEventually { account.promoted.count == 1 }
        runner.settingsOpened()
        await runner.resolveAfterLaunch()
        try? await Task.sleep(for: .milliseconds(80))
        promoting.release()
        _ = await connectEventually { account.committedKey == connectKey }
        runner.settingsOpened()
        try? await Task.sleep(for: .milliseconds(80))
        check(script.count("connect/confirm") == 1 && account.promoted.count == 1 && !script.log.contains { $0.hasPrefix("key/revoke") },
              "during the promote and after it nothing starts a second resolution: \(script.log)")
    }
}

/// Disconnect while the leftover's confirm is on its way: the confirm gets no answer, and Disconnect waits for the next step — the
/// cancel its click recorded (too late: that key revoked) — before it deletes the daily key; the confirm's answer alone never lets it
/// go on.
@MainActor
private func disconnectWaitsForItsOwnStep() async {
    let script = ConnectScript(confirms: [.failure(.timedOut)], cancels: [tooLate])
    let hold = ConnectHold()
    script.onConfirm = { hold.wait() }
    let (runner, fakes, _) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate()
    fakes.origin = .origin(.paste)   // the daily key pasted: deleted here only
    await runner.resolveAfterLaunch()
    _ = await connectEventually { script.count("connect/confirm") == 1 }
    runner.disconnect()
    try? await Task.sleep(for: .milliseconds(30))
    hold.release()
    _ = await connectEventually { !runner.disconnecting }
    let revoked = script.log.firstIndex(of: "key/revoke  Bearer \(connectKey)"), removed = script.log.firstIndex(of: "daily key removed")
    check(revoked != nil && removed != nil && revoked! < removed!,
          "Disconnect waited for its own step (cancel, too late, revoked) before deleting the daily key: \(script.log)")
}

/// The daily item already holds the candidate's key (its own promote, the process gone before it was recorded done): a repeated
/// confirm promotes again, never stale, never revoked.
@MainActor
private func ownPromoteNeverRevoked() async {
    let script = ConnectScript(confirms: [connectConfirmedRepeat])
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate()
    fakes.daily.key = connectKey
    await runner.resolveAfterLaunch()
    let done = await connectEventually { fakes.candidate.stored == nil }
    check(done && account.committedKey == connectKey && !script.log.contains { $0.hasPrefix("key/revoke") },
          "its own promote's key is never revoked by a repeated answer: \(script.log)")
}

@MainActor
private func promotePermissionStays() async {
    let script = ConnectScript(polls: [connectPending], confirms: [connectConfirmedRepeat])
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate()
    account.promotes = [.needsPermission]
    runner.connect()
    _ = await connectEventually { runner.phase == .needsPermission(.promote) }
    try? await Task.sleep(for: .milliseconds(80))
    check(runner.phase == .needsPermission(.promote) && runner.outcome == nil,
          "Connect finds a promote that needs permission: Allow… stays on screen (no offline line): \(runner.phase)")
    runner.allowSavingKey()
    let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
    check(connected && account.promoted.last?.access == .interactive && script.count("connect/start") == 0,
          "Allow… promotes it (interactively), no new attempt")
}

/// Codex on PR #604 round 3, finding 2: the paste lands while Connect reads the daily key (after the click, before any start).
@MainActor
private func pasteWhileStartingWins() async {
    let script = ConnectScript()
    let (runner, fakes, account) = await makeConnectRunner(script)
    let hold = ConnectHold()
    fakes.dailyReadHold = hold
    runner.connect()
    let reading = await connectEventually { !fakes.dailyContentReads.isEmpty }
    account.paste(pastedKey)
    runner.pasteReplacedKey()
    let ended = runner.phase == .idle
    hold.release()
    try? await Task.sleep(for: .milliseconds(120))
    check(reading && ended && runner.phase == .idle && script.count("connect/start") == 0 && fakes.opened.isEmpty
              && account.promoted.isEmpty && account.committedKey == pastedKey,
          "a paste written while Connect starts ends that attempt: nothing sent or opened, the paste stays: \(script.log)")
    fakes.dailyReadHold = nil
    runner.connect()
    let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
    check(connected && account.promoted.last?.dailyBefore == KeychainSecret.digest(pastedKey),
          "a paste written before the click is replaced by Connect, as asked: \(script.log)")
}

/// Codex on PR #604 round 3, finding 5: a resolved attempt's leftover is garbage; the Connect click may let the keychain ask.
@MainActor
private func doneLeftoverFromTheClick() async {
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        let left = connectCandidate()
        fakes.candidate.stored = left
        fakes.intents.record(left.attempt, .done)   // promoted earlier; its item would not go
        fakes.candidate.answerDeletes([false, false])   // the launch's silent delete and the click's silent one refused
        await runner.resolveAfterLaunch()
        _ = await connectEventually { script.count("candidate delete refused") == 1 }
        runner.connect()
        let connected = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(connected && script.log.contains("candidate deleted interactive") && script.count("connect/start") == 1
                  && script.count("connect/confirm") == 1,
              "a leftover refused silently is deleted from the Connect click (interactively), then the attempt goes on: \(script.log)")
    }
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        let left = connectCandidate()
        fakes.candidate.stored = left
        fakes.intents.record(left.attempt, .done)
        fakes.candidate.answerDeletes([false, false, false])   // silently and from the click; the paste's step silently too
        runner.connect()
        let refused = await connectEventually { runner.phase == .idle && runner.outcome != nil }
        check(refused && runner.outcome == .removeRefused(-25244) && script.count("connect/start") == 0 && fakes.candidate.stored == left,
              "refused from the click too: its line, nothing starts, the item stays: \(String(describing: runner.outcome))")
        account.paste(pastedKey)
        runner.pasteReplacedKey()
        checkEqual(fakes.intents.intent(for: SkyStudioConnectIntents.anyAttempt), .disconnect, "a paste still records meanwhile")
        runner.connect()
        let started = await connectEventually { script.count("connect/start") == 1 }
        check(started && fakes.candidate.stored != left && script.count("candidate deleted interactive") == 1,
              "the next click asks again (allowed this time), deletes it and starts: never a dead end: \(script.log)")
    }
}
