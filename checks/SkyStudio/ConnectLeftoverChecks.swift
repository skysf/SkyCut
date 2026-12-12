import Foundation

// One-click «Connect Sky Studio», review round 1 of PR #604 (Codex CXCONNECT1), on the fakes (ConnectFakes):
// 1. a candidate left over whose item can't be read (needs permission, or unavailable) is never overwritten: Connect starts
//    nothing and opens nothing, the item stays as it was, Settings says Not sure yet (Allow… when it needs the user);
// 2. what the user asked is recorded before acting: a Disconnect while the candidate has no answer, then a restart, never
//    confirms that candidate again; a candidate promoted whose item would not go is deleted after a restart, never promoted
//    again, also after an offline Disconnect;
// 3. an old Disconnect never deletes a key stored since: a paste while its revoke is on its way leaves the new key alone;
// 4. an answer SkyCut can't tell (a confirm 2xx without `confirmed: true`) keeps the candidate (Not sure yet), and a later real
//    answer promotes it; a cancel that says `revoked` ends the connection;
// 5. a committed candidate's revoke that Sky Studio does not confirm is remembered and has its own line, also in a new runner,
//    beside the pasted key's line;
// 7. a confirm on its way from the background resolver is unsettled for AI calls (connecting), then settled again.
// Round 2's findings: ConnectRaceChecks. No network, no keychain, nothing of the user's.

@MainActor
func runConnectLeftoverChecks() async {
    await unreadableLeftover()
    await durableExits()
    await promotedLeftover()
    await disconnectBoundToItsKey()
    await unknownAnswersKeepTheCandidate()
    await unconfirmedRevokeIsSaid()
    await backgroundConfirmActivity()
}

@MainActor
private func unreadableLeftover() async {
    for read in [SkyStudioConnectCandidateItem.Read.needsPermission, .unavailable] {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        let left = connectCandidate()
        fakes.candidate.stored = left
        fakes.candidate.answerSilentRead(read)
        runner.connect()
        let refused = await connectEventually { runner.phase == .idle }
        try? await Task.sleep(for: .milliseconds(60))
        check(refused && script.count("connect/start") == 0 && fakes.opened.isEmpty && fakes.candidate.stored == left
                  && account.promoted.isEmpty && runner.notSure,
              "a leftover that can't be read (\(read)): Connect starts nothing, opens nothing, and the item is untouched: \(script.log)")
        checkEqual(runner.candidateNeedsPermission, read == .needsPermission, "\(read): Allow… only when the read needs the user")
        runner.settingsOpened()
        try? await Task.sleep(for: .milliseconds(60))
        check(script.count("connect/start") == 0 && fakes.candidate.stored == left, "\(read): opening Settings starts nothing either")
    }
}

@MainActor
private func durableExits() async {
    // Disconnect while the candidate's confirm has no answer; the keychain refuses its intent write and the cancel gets no answer.
    let lost = SkyStudioStub.Reply.failure(.timedOut)
    let script = ConnectScript(confirms: [lost], cancels: [lost])
    let fakes: ConnectFakes, account: ConnectFakeAccount
    weak var before: SkyStudioConnectResolver?
    do {
        let (runner, made, port) = await makeConnectRunner(script)
        (fakes, account) = (made, port)
        fakes.candidate.stored = connectCandidate()
        await runner.resolveAfterLaunch()
        _ = await connectEventually { script.count("connect/confirm") >= 1 }
        fakes.origin = .origin(.paste)
        runner.disconnect()
        _ = await connectEventually { !runner.disconnecting && script.count("connect/cancel") >= 1 }
        let recorded = script.log.firstIndex { $0 == "intent disconnect left-from-before" }
        let cancelled = script.log.firstIndex { $0.hasPrefix("connect/cancel") }
        check(fakes.intents.intent(for: "left-from-before") == .disconnect && recorded != nil && cancelled != nil && recorded! < cancelled!,
              "Disconnect is recorded for the candidate before anything is sent: \(script.log)")
        before = runner.resolver
    }
    // A restart: the old process gone first (its loop, still asking the lost cancel, ends after its step: a second loop in one
    // process never happens in the App), then a new runner on the same item and exits; Sky Studio now says it was committed.
    check(await connectEventually { before == nil }, "the old runner's loop is gone before the restart")
    script.setCancels([.http(200, #"{"cancelled": false, "status": "confirmed"}"#)])
    script.setConfirms([connectConfirmed])
    let restarted = SkyStudioConnect(account: account, services: fakes.services())
    let confirmsBefore = script.count("connect/confirm"), promotesBefore = account.promoted.count
    await restarted.resolveAfterLaunch()
    let resolved = await connectEventually { fakes.candidate.stored == nil }
    check(resolved && script.count("connect/confirm") == confirmsBefore && account.promoted.count == promotesBefore
              && script.log.contains("key/revoke  Bearer \(connectKey)"),
          "after a restart the recorded Disconnect wins: cancelled, the committed key revoked, never confirmed or promoted: \(script.log)")
    check(!fakes.intents.load().contains { $0.attempt == "left-from-before" }, "its records go with the item")
}

@MainActor
private func promotedLeftover() async {
    // Promoted, but the keychain would not delete the candidate item; a key pasted since; then a restart: the leftover is the
    // attempt promoted already (recorded as done), so it goes without a confirm and never overwrites the pasted key.
    do {
        let script = ConnectScript()
        let (runner, fakes, account) = await makeConnectRunner(script)
        account.promoteLeavesCandidate = true
        runner.connect()
        let promoted = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        check(promoted && fakes.candidate.stored != nil, "promoted, and the candidate item stayed (its delete refused)")
        account.paste("sk-" + String(repeating: "N", count: 43))
        script.setConfirms([.http(200, #"{"confirmed": true, "repeat": true}"#)])
        let restarted = SkyStudioConnect(account: account, services: fakes.services())
        let confirmsBefore = script.count("connect/confirm"), promotesBefore = account.promoted.count
        await restarted.resolveAfterLaunch()
        let gone = await connectEventually { fakes.candidate.stored == nil }
        check(gone && script.count("connect/confirm") == confirmsBefore && account.promoted.count == promotesBefore
                  && account.committedKey == "sk-" + String(repeating: "N", count: 43),
              "a promoted attempt's leftover is deleted after a restart, never confirmed or promoted over the key pasted since: \(script.log)")
    }
    // The same leftover, then an offline Disconnect (its cancel unanswered), then a restart: still never promoted again.
    do {
        let script = ConnectScript(cancels: [.failure(.timedOut)], revoke: .failure(.timedOut))
        let (runner, fakes, account) = await makeConnectRunner(script)
        account.promoteLeavesCandidate = true
        runner.connect()
        _ = await connectEventually { account.committedKey == connectKey && runner.phase == .idle }
        runner.disconnect()
        _ = await connectEventually { !runner.disconnecting }
        script.setConfirms([.http(200, #"{"confirmed": true, "repeat": true}"#)])
        script.setCancels([.http(200, #"{"cancelled": false, "status": "confirmed"}"#)])
        let restarted = SkyStudioConnect(account: account, services: fakes.services())
        let confirmsBefore = script.count("connect/confirm"), promotesBefore = account.promoted.count
        await restarted.resolveAfterLaunch()
        let gone = await connectEventually { fakes.candidate.stored == nil }
        check(gone && script.count("connect/confirm") == confirmsBefore && account.promoted.count == promotesBefore,
              "promoted, then an offline Disconnect, then a restart: the leftover goes, never confirmed or promoted again: \(script.log)")
    }
}

@MainActor
private func disconnectBoundToItsKey() async {
    // A paste lands while Disconnect's revoke is on its way: the delete was bound to the key Disconnect began with.
    let script = ConnectScript()
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.origin = .origin(.connect)
    await runner.refreshOrigin()
    let pasted = "sk-" + String(repeating: "P", count: 43)
    script.onRevoke = { DispatchQueue.main.sync { MainActor.assumeIsolated { account.paste(pasted) } } }
    runner.disconnect()
    _ = await connectEventually { !runner.disconnecting }
    check(account.removed == 0 && account.removals.first?.expected == .of(connectDailyKey) && account.committedKey == pasted,
          "an old Disconnect never deletes a key stored since: its delete names the key it began with: \(account.removals)")
    checkEqual(account.removals.first?.mark, SkyStudioConnectFlow.keyMark(connectDailyKey), "the dead-key mark is that key's SHA-256")
    check(runner.note == nil, "nothing said, the new key still in use")
}

@MainActor
private func unknownAnswersKeepTheCandidate() async {
    let script = ConnectScript(confirms: [.http(200, "{}")])
    let (runner, fakes, account) = await makeConnectRunner(script)
    runner.connect()
    let unsure = await connectEventually { runner.notSure && runner.phase == .idle }
    check(unsure && account.promoted.isEmpty && fakes.candidate.stored != nil && fakes.candidate.deletes == 0,
          "a confirm 2xx without confirmed: true is no answer: kept, Not sure yet, never promoted or deleted")
    script.setConfirms([connectConfirmed])
    runner.settingsOpened()
    let promoted = await connectEventually { account.committedKey == connectKey }
    check(promoted, "the real answer later promotes it")
    // A cancel that says revoked (committed, revoked since): the candidate deleted and the daily key's generation ended.
    let revoking = ConnectScript(confirms: [.failure(.timedOut)], cancels: [.http(200, #"{"cancelled": false, "status": "revoked"}"#)])
    let (other, otherFakes, otherAccount) = await makeConnectRunner(revoking)
    other.connect()
    _ = await connectEventually { other.phase == .finishing && revoking.count("connect/confirm") >= 1 }
    other.cancel()
    let ended = await connectEventually { otherFakes.candidate.stored == nil && otherAccount.ended == 1 }
    check(ended && other.outcome == .connectionEnded, "cancel revoked: the connection ended, the daily key asked again")
}

@MainActor
private func unconfirmedRevokeIsSaid() async {
    // Disconnect with a pending candidate that turns out committed; its own revoke gets no answer (the daily key is pasted).
    let script = ConnectScript(confirms: [.failure(.timedOut)], cancels: [.http(200, #"{"cancelled": false, "status": "confirmed"}"#)],
                               revoke: .failure(.timedOut))
    let (runner, fakes, _) = await makeConnectRunner(script)
    fakes.origin = .origin(.paste)
    fakes.candidate.stored = connectCandidate()
    await runner.resolveAfterLaunch()
    _ = await connectEventually { script.count("connect/confirm") >= 1 }
    runner.disconnect()
    _ = await connectEventually { !runner.disconnecting && fakes.candidate.stored == nil }
    check(runner.revokeUnconfirmed && runner.note == .stillWorksInSkyStudio && fakes.intents.revokeUnconfirmed(),
          "the committed candidate's revoke unconfirmed: its own line (Open Sky Studio) and remembered, beside the pasted key's line")
    let later = SkyStudioConnect(account: ConnectFakeAccount(script: script, candidate: fakes.candidate, daily: fakes.daily),
                                 services: fakes.services())
    later.settingsOpened()
    check(later.revokeUnconfirmed, "Settings says it again in a new runner (after a restart)")
    // A paste supersedes a pending candidate that turns out committed; its revoke gets no answer: said and remembered too.
    let pasting = ConnectScript(confirms: [.failure(.timedOut)], cancels: [.http(200, #"{"cancelled": false, "status": "confirmed"}"#)],
                                revoke: .failure(.timedOut))
    let (other, otherFakes, _) = await makeConnectRunner(pasting)
    otherFakes.candidate.stored = connectCandidate()
    await other.resolveAfterLaunch()
    _ = await connectEventually { pasting.count("connect/confirm") >= 1 }
    other.pasteReplacedKey()   // Settings' Save Key, once the keychain stored the paste
    let revoked = await connectEventually { pasting.log.contains("key/revoke  Bearer \(connectKey)") && otherFakes.candidate.stored == nil }
    check(revoked && other.revokeUnconfirmed && otherFakes.intents.revokeUnconfirmed(),
          "a paste over a committed candidate whose revoke is unconfirmed: its line, remembered")
}

@MainActor
private func backgroundConfirmActivity() async {
    // The background resolver (a leftover at launch, the layout idle): connecting while its confirm is on its way.
    let resolving = ConnectScript()
    let (quiet, quietFakes, quietAccount) = await makeConnectRunner(resolving)
    quietFakes.candidate.stored = connectCandidate()
    let held = ConnectHold()
    resolving.onConfirm = { held.wait() }
    await quiet.resolveAfterLaunch()
    let onItsWay = await connectEventually { resolving.count("connect/confirm") >= 1 }
    check(onItsWay && quiet.phase == .idle && quietAccount.activities.last == .connecting,
          "a confirm on its way from the background: unsettled for AI calls while it is out")
    held.release()
    let settled = await connectEventually { quietAccount.committedKey == connectKey && quietAccount.activities.last == SkyStudioConnectActivity.none }
    check(settled, "its answer in: promoted and settled")
}
