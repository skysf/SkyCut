import Foundation
import Security

// One-click «Connect Sky Studio» (CONNECT0 Revision 2 §5, §7.2): Disconnect for every origin and answer (a Connect key revoked in
// Sky Studio first, `already`, 401, 409, a timeout or a 5xx said as "did not confirm", the keychain refusing the delete; a pasted or
// legacy key never sent anywhere; a candidate first: its cancel, and key/revoke when it turns out committed), this install's proof
// (made only when absent with an add, the winner read back, permission, a timeout that never rotates, a damaged or foreign record
// replaced) and the keychain executor refusing a stale generation before any native call. No network, no keychain.

@MainActor
func runConnectDisconnectChecks() async {
    let cases: [(String, KeychainSecret.StoredOrigin, SkyStudioStub.Reply, SkyStudioConnectRemove, SkyStudioDisconnectNote?, Bool)] = [
        ("Connect key, revoked", .origin(.connect), .http(200, #"{"revoked": true}"#), .removed, nil, true),
        ("Connect key, already", .origin(.connect), .http(200, #"{"revoked": true, "already": true}"#), .removed, nil, true),
        ("Connect key, revoked before (401)", .origin(.connect), connectRefusal(401, "invalid_key"), .removed, nil, true),
        ("a web key behind a Connect origin (409)", .origin(.connect), connectRefusal(409, "not_connect_key"), .removed, .stillWorksInSkyStudio, true),
        ("Connect key, timeout", .origin(.connect), .failure(.timedOut), .removed, .revokeNotConfirmed, true),
        ("Connect key, 5xx", .origin(.connect), connectRefusal(502, "bad_gateway"), .removed, .revokeNotConfirmed, true),
        ("a pasted key", .origin(.paste), .http(200, #"{"revoked": true}"#), .removed, .stillWorksInSkyStudio, false),
        ("a legacy key", .legacy, .http(200, #"{"revoked": true}"#), .removed, .stillWorksInSkyStudio, false),
        ("an origin that cannot be read", .unreadable, .http(200, #"{"revoked": true}"#), .removed, .stillWorksInSkyStudio, false),
        ("the keychain refuses the delete", .origin(.connect), .http(200, #"{"revoked": true}"#), .refused(-25244), .removeRefused(-25244), true)
    ]
    for (name, origin, revoke, removal, note, revokes) in cases {
        let script = ConnectScript(revoke: revoke)
        let (runner, fakes, account) = await makeConnectRunner(script)
        fakes.origin = origin
        account.removeAnswer = removal
        await runner.refreshOrigin()
        runner.disconnect()
        let done = await connectEventually { !runner.disconnecting && account.removed == 1 }
        check(done && runner.note == note, "Disconnect, \(name): \(String(describing: runner.note)), expected \(String(describing: note))")
        let asked = script.log.filter { $0.hasPrefix("key/revoke") }
        checkEqual(asked, revokes ? ["key/revoke  Bearer \(connectDailyKey)"] : [],
                   "Disconnect, \(name): \(revokes ? "the daily key's own Bearer, before the local delete" : "no request at all (local only)")")
        if revokes, let revokedAt = script.log.firstIndex(of: "key/revoke  Bearer \(connectDailyKey)"), let removedAt = script.log.firstIndex(of: "daily key removed") {
            check(revokedAt < removedAt, "Disconnect, \(name): revoked in Sky Studio first, then removed here")
        }
        checkEqual(runner.keyOrigin == .none, removal == .removed, "Disconnect, \(name): the origin goes only when the key is gone")
    }
    // A candidate first: its intent turns to disconnect; a cancel that comes too late revokes that key; then the daily key.
    let script = ConnectScript(confirms: [.failure(.notConnectedToInternet)], cancels: [.http(200, #"{"cancelled": false, "status": "confirmed"}"#)])
    let (runner, fakes, account) = await makeConnectRunner(script)
    fakes.candidate.stored = connectCandidate(.confirm)
    await runner.resolveAfterLaunch()
    _ = await connectEventually { runner.notSure }
    runner.disconnect()
    let done = await connectEventually { !runner.disconnecting && account.removed == 1 }
    let candidateRevoked = script.log.firstIndex(of: "key/revoke  Bearer \(connectKey)")
    let dailyRevoked = script.log.firstIndex(of: "key/revoke  Bearer \(connectDailyKey)")
    check(done && candidateRevoked != nil && dailyRevoked != nil && candidateRevoked! < dailyRevoked!,
          "Disconnect with a candidate: its cancel came too late, so that key is revoked first, then the daily key: \(script.log)")
    check(fakes.candidate.stored == nil && account.promoted.isEmpty, "the candidate is gone and never promoted")
    await runConnectInstallChecks()
    await runConnectStaleWriteChecks()
}

/// The install proof with an injected reader (the cache) and an injected store: made only when absent (an add, never an update),
/// the winner read back, permission from the click, a timeout that never rotates, a damaged or foreign record replaced.
@MainActor
private func runConnectInstallChecks() async {
    final class Keychain: @unchecked Sendable {
        let lock = NSLock()
        var value: KeychainSecret.ReadResult
        var adds: [KeychainSecret.AddResult]
        var calls: [String] = []
        var silentAnswer: KeychainSecret.ReadResult?
        /// What the item holds after an add answered duplicate (another writer's record).
        var afterDuplicate: KeychainSecret.ReadResult?
        init(_ value: KeychainSecret.ReadResult, adds: [KeychainSecret.AddResult] = []) { self.value = value; self.adds = adds }
        func read(_ access: KeychainSecret.Access) -> KeychainSecret.ReadResult {
            lock.withLock {
                calls.append("read \(access == .silent ? "silent" : "interactive")")
                if access == .silent, let silentAnswer { return silentAnswer }
                return value
            }
        }
        var store: SkyStudioConnectInstall.Store {
            SkyStudioConnectInstall.Store(
                add: { [self] text, access in
                    lock.withLock {
                        calls.append("add \(access == .silent ? "silent" : "interactive")")
                        let answer = adds.isEmpty ? .added : adds.removeFirst()
                        if answer == .added { value = .key(text) }
                        if answer == .duplicate, let afterDuplicate { value = afterDuplicate }
                        return answer
                    }
                },
                replace: { [self] text, access in
                    lock.withLock { calls.append("replace \(access == .silent ? "silent" : "interactive")"); value = .key(text); return .saved }
                })
        }
    }
    let owner = SkyStudioConnectInstall.Owner(uid: 501, bundleID: "com.srtflow.SrtFlow")
    func record(_ proof: String, uid: UInt32 = 501, bundle: String = "com.srtflow.SrtFlow") -> String {
        SkyStudioConnectInstall.encoded(.init(proof: proof, uid: uid, bundleID: bundle, createdAt: moment()))!
    }
    func run(_ keychain: Keychain) async -> SkyStudioConnectInstall.Answer {
        let cache = KeychainSecretCache(timeout: .milliseconds(300)) { keychain.read($0) }
        return await SkyStudioConnectInstall.proof(cache: cache, store: keychain.store, owner: owner, now: moment())
    }
    let absent = Keychain(.missing)
    let made = await run(absent)
    if case .proof(let proof) = made {
        check(SkyStudioConnectInstall.isWellFormed(proof), "a new proof is 32 random bytes, base64url")
        checkEqual(absent.calls, ["read silent", "add silent"], "absent: one silent read, then an add (never an update)")
        if case .key(let text) = absent.value {
            checkEqual(SkyStudioConnectInstall.proof(in: text, owner: owner), proof, "the record holds the proof, this user and this app")
        }
    } else { check(false, "absent: a proof is made (\(made))") }

    let winner = "W" + String(repeating: "w", count: 42)
    let raced = Keychain(.missing, adds: [.duplicate])
    raced.afterDuplicate = .key(record(winner))
    checkEqual(await run(raced), .proof(winner), "another writer first (errSecDuplicateItem): its proof is read back and used")
    check(!raced.calls.contains { $0.hasPrefix("replace") }, "and never overwritten")

    let kept = "K" + String(repeating: "k", count: 42)
    let stored = Keychain(.key(record(kept)))
    check(await run(stored) == .proof(kept) && !stored.calls.contains { $0.hasPrefix("add") || $0.hasPrefix("replace") },
          "a stored proof of this user and app is used as it is")
    for (name, text) in [("damaged", "{not json"), ("wrong length", record("short")), ("another macOS user", record(kept, uid: 502)),
                         ("another app", record(kept, bundle: "com.srtflow.SrtFlow.beta"))] {
        let foreign = Keychain(.key(text))
        let answer = await run(foreign)
        check(answer != .proof(kept) && foreign.calls.contains("replace silent"), "a \(name) record is replaced with a new proof")
    }
    let asks = Keychain(.key(record(kept)))
    asks.silentAnswer = .needsPermission
    check(await run(asks) == .proof(kept) && asks.calls.contains("read interactive"),
          "a read the keychain asks about goes the click's path (interactive), and keeps the proof")
    let slow = Keychain(.missing)
    let slowAnswer: SkyStudioConnectInstall.Answer = await {
        let cache = KeychainSecretCache(timeout: .milliseconds(50)) { _ in try? await Task.sleep(for: .milliseconds(400)); return .missing }
        return await SkyStudioConnectInstall.proof(cache: cache, store: slow.store, owner: owner, now: moment())
    }()
    check(slowAnswer == .slow && slow.calls.isEmpty, "a read that times out says try again and never makes a new proof")
    let refusing = Keychain(.missing, adds: [.failed(-25293)])
    checkEqual(await run(refusing), .refused(-25293), "an add the keychain refuses starts nothing")
}

/// The keychain executor refuses a write or delete whose generation is stale before any native call (so this touches no keychain).
@MainActor
private func runConnectStaleWriteChecks() async {
    let generation = KeychainGeneration()
    let old = generation.current
    generation.bump()
    let never = KeychainSecret(service: "check.srtflow.never-written", account: "stale", keychainName: "never written")
    checkEqual(await never.save("sk-x", origin: .connect, access: .silent, expecting: generation.expecting(old)), .stale,
               "a write that expects an older generation is refused in the executor")
    checkEqual(await never.remove(expecting: generation.expecting(old)), .stale, "a delete that expects an older generation is refused")
    checkEqual(await never.promote("sk-x", removing: never, access: .silent, expecting: generation.expecting(old)), .stale,
               "a promote that expects an older generation is refused")
    // The install proof is never synchronised to other Macs (CONNECT0 R9): what `add` asks the keychain for, read as a value.
    let item = SkyStudioConnectInstall.secret.newItem("proof")
    check((item[kSecAttrSynchronizable as String] as? Bool) == false && item[kSecAttrService as String] as? String == SkyStudioKey.defaultService
          && item[kSecAttrAccount as String] as? String == "connect-install" && item[kSecValueData as String] as? Data == Data("proof".utf8),
          "the install proof is added under the key's own service as connect-install, never synchronised")
}
