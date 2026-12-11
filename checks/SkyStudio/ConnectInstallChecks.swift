import Foundation
import Security

// One-click «Connect Sky Studio» (CONNECT0 Revision 1 §5, §7.2): Disconnect (a Connect key revoked in Sky Studio and removed
// here, each result said apart; a pasted key only removed here; the keychain refusing the delete), the launch's confirm of a key
// stored but never confirmed, and this install's credential (made once, reused; silent first). Fakes: ConnectFakes, and an
// injected keychain reader / writer for the credential. No network, no keychain.

@MainActor
func runConnectDisconnectChecks() async {
    let cases: [(String, KeychainSecret.Origin?, SkyStudioStub.Reply, Int32?, SkyStudioDisconnectNote?, Bool)] = [
        ("Connect key, online", .connect, .http(200, #"{"revoked": true}"#), nil, nil, true),
        ("Connect key, offline", .connect, .failure(.notConnectedToInternet), nil, .stillActiveThere, true),
        ("Connect key, 5xx", .connect, connectRefusal(502, "bad_gateway"), nil, .stillActiveThere, true),
        ("Connect key already revoked", .connect, connectRefusal(401, "invalid_key"), nil, nil, true),
        ("a web key behind a Connect origin", .connect, connectRefusal(409, "not_connect_key"), nil, .stillWorksInSkyStudio, true),
        ("a pasted key", .paste, .http(200, #"{"revoked": true}"#), nil, .stillWorksInSkyStudio, false),
        ("an origin that cannot be read", nil, .http(200, #"{"revoked": true}"#), nil, .stillWorksInSkyStudio, false),
        ("the keychain refuses the delete", .connect, .http(200, #"{"revoked": true}"#), -25244, .removeRefused(-25244), true)
    ]
    for (name, origin, revoke, refused, note, revokes) in cases {
        let script = ConnectScript(revoke: revoke)
        SkyStudioStub.reset { script.reply($0) }
        let fakes = ConnectFakes(), account = ConnectFakeAccount(script: script)
        fakes.origin = origin
        account.removeAnswer = refused
        let runner = SkyStudioConnect(account: account, services: fakes.services())
        await runner.refreshOrigin()
        runner.disconnect()
        let done = await connectEventually { !runner.disconnecting && account.removed == 1 }
        check(done && runner.note == note, "Disconnect, \(name): \(String(describing: runner.note)), expected \(String(describing: note))")
        let asked = script.log.filter { $0.hasPrefix("key/revoke") }
        checkEqual(asked.count, revokes ? 1 : 0, "Disconnect, \(name): \(revokes ? "revoked in Sky Studio first" : "no request at all (local only)")")
        if revokes { checkEqual(asked.first, "key/revoke Bearer \(connectKey)", "Disconnect, \(name): the revoke is the key's own Bearer") }
        checkEqual(runner.keyOrigin == nil, refused == nil, "Disconnect, \(name): the key's origin goes only when the key is gone")
        fakes.scratch.remove()
    }
    await runConnectLaunchChecks()
    await runConnectInstallChecks()
}

@MainActor
private func runConnectLaunchChecks() async {
    let cases: [(String, KeychainSecret.Origin?, Bool, SkyStudioStub.Reply, Bool, Bool, Int)] = [
        // name, origin, already marked, confirm answer, marked after, removed, confirms asked
        ("stored, never confirmed", .connect, false, .http(200, #"{"confirmed": true, "revoked": 1}"#), true, false, 1),
        ("swept: 401", .connect, false, connectRefusal(401, "invalid_key"), false, true, 1),
        ("too late: 410", .connect, false, connectRefusal(410, "connect_expired"), false, true, 1),
        ("offline", .connect, false, .failure(.notConnectedToInternet), false, false, 1),
        ("confirmed already", .connect, true, .http(200, "{}"), true, false, 0),
        ("a pasted key", .paste, false, .http(200, "{}"), false, false, 0)
    ]
    for (name, origin, marked, answer, markedAfter, removed, asked) in cases {
        let script = ConnectScript(confirms: [answer])
        SkyStudioStub.reset { script.reply($0) }
        let fakes = ConnectFakes(), account = ConnectFakeAccount(script: script)
        fakes.origin = origin
        if marked { fakes.scratch.defaults.set(SkyStudioConnectFlow.keyMark(connectKey), forKey: SkyStudioConnect.confirmedKey) }
        let runner = SkyStudioConnect(account: account, services: fakes.services())
        await runner.confirmAfterLaunch(key: connectKey)
        checkEqual(script.log.filter { $0.hasPrefix("connect/confirm") }.count, asked, "launch, \(name): confirms asked")
        checkEqual(fakes.scratch.defaults.string(forKey: SkyStudioConnect.confirmedKey) == SkyStudioConnectFlow.keyMark(connectKey), markedAfter,
                   "launch, \(name): the confirmed mark")
        checkEqual(account.removed, removed ? 1 : 0, "launch, \(name): a dead key is removed, nothing else is")
        checkEqual(runner.outcome, removed ? .didNotFinish : nil, "launch, \(name): \"did not finish\" only for a dead key")
        fakes.scratch.remove()
    }
}

/// The install credential with an injected reader (the cache) and writer: made once (silently), reused, remade only when the
/// stored text is not one; a write the keychain asks about is tried once more from the click; a refusal starts nothing.
@MainActor
private func runConnectInstallChecks() async {
    final class Store: @unchecked Sendable {
        let lock = NSLock()
        var value: KeychainSecret.ReadResult
        var answers: [KeychainSecret.SaveResult]
        var writes: [(String, KeychainSecret.Access)] = []
        init(_ value: KeychainSecret.ReadResult, answers: [KeychainSecret.SaveResult] = []) { self.value = value; self.answers = answers }
        func read(_ access: KeychainSecret.Access) -> KeychainSecret.ReadResult { lock.withLock { value } }
        func write(_ text: String, _ access: KeychainSecret.Access) -> KeychainSecret.SaveResult {
            lock.withLock {
                writes.append((text, access))
                let answer = answers.isEmpty ? .saved : answers.removeFirst()
                if answer == .saved { value = .key(text) }
                return answer
            }
        }
    }
    func run(_ store: Store) async -> (SkyStudioConnectInstall.Answer, SkyStudioConnectInstall.Answer) {
        let cache = KeychainSecretCache(timeout: .milliseconds(500)) { store.read($0) }
        let first = await SkyStudioConnectInstall.proof(cache: cache) { store.write($0, $1) }
        return (first, await SkyStudioConnectInstall.proof(cache: cache) { store.write($0, $1) })
    }
    let missing = Store(.missing)
    let (made, again) = await run(missing)
    if case .proof(let proof) = made {
        check(SkyStudioConnectInstall.isWellFormed(proof), "a new credential is 32 random bytes, base64url (43 characters)")
        checkEqual(missing.writes.map(\.0), [proof], "it is stored once")
        checkEqual(missing.writes.map(\.1), [.silent], "silently")
    } else { check(false, "no credential: one is made (\(made))") }
    checkEqual(again, made, "the next attempt reuses it")

    let kept = "K" + String(repeating: "k", count: 42)
    let stored = Store(.key(kept))
    let (read, _) = await run(stored)
    check(read == .proof(kept) && stored.writes.isEmpty, "a stored credential is used as it is, never rewritten")

    let odd = Store(.key("not-a-credential"))
    let (remade, _) = await run(odd)
    check(remade != .proof("not-a-credential") && odd.writes.count == 1, "a stored text that is not one SkyCut made is replaced")

    let asks = Store(.missing, answers: [.needsPermission, .saved])
    let (allowed, _) = await run(asks)
    check(allowed != .refused(errSecInteractionNotAllowed) && asks.writes.map(\.1) == [.silent, .interactive],
          "a write the keychain asks about is tried once more, from the user's click: \(asks.writes.map(\.1))")

    let refuses = Store(.missing, answers: [.failed(-25293)])
    let (refused, _) = await run(refuses)
    checkEqual(refused, .refused(-25293), "a write the keychain refuses starts nothing")

    let unreadable = Store(.failed(-25300))
    let (failed, _) = await run(unreadable)
    check(failed == .refused(-25300) && unreadable.writes.isEmpty, "a credential the keychain will not read is never replaced")
}
