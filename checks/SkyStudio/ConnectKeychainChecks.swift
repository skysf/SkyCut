import Foundation
import Security

// One-click «Connect Sky Studio», the keychain jobs themselves (Codex on PR #604, round 1 findings 6 and 8, round 2 findings 1, 3,
// 4, 7, 8), on a stand-in at the native boundary — an in-memory keychain that records every native call with the process's
// interaction switch and whether KeychainDialogs counted it — never the real keychain (this process is locked too):
// - every write and delete is checked against the content it names in the same job: a mismatch is refused with the item untouched
//   and no write call at all; a match acts; promote writes only while the daily item holds what the attempt began with, deletes the
//   candidate only while it holds what was named, and a daily item already holding the key is promoted again, never stale;
// - the generation advances inside the job (a job queued right behind it already sees it);
// - every native call runs in its access tier (silent: interaction off, put back after), and only interactive calls count in
//   KeychainDialogs;
// - once a check process locked the keychain, nothing reaches the real one: a KeychainSecret without a stand-in uses the lock;
// - round 3 (Codex CXCONNECT1R3): a delete naming the generation it was read at is refused after any write since (the very same
//   key re-pasted too), and a paste's own step runs in its job before the generation moves (finding 3); a process without a
//   bundle identifier is never handed the real keychain (finding 6).

/// An in-memory keychain behind the native boundary: items by service and account, each call logged.
final class ConnectKeychainStandIn: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: (data: Data, generic: Data?)] = [:]
    private var log: [String] = []
    private var on = true

    var events: [String] { lock.withLock { log } }
    var allowed: Bool { lock.withLock { on } }
    func clearLog() { lock.withLock { log = [] } }
    func held(_ account: String) -> String? { lock.withLock { items[account].map { String(decoding: $0.data, as: UTF8.self) } } }
    func put(_ account: String, _ value: String?) { lock.withLock { items[account] = value.map { (Data($0.utf8), nil) } } }

    private func note(_ call: String, _ query: [String: Any]) {
        let account = query[kSecAttrAccount as String] as? String ?? "?"
        log.append("\(call) \(account) allowed=\(on) dialog=\(KeychainDialogs.mayBeOpen)")
    }

    var native: KeychainNative {
        KeychainNative(
            copyMatching: { [self] query in
                lock.withLock {
                    note("read", query)
                    guard let item = items[query[kSecAttrAccount as String] as? String ?? ""] else { return (errSecItemNotFound, nil) }
                    if query[kSecReturnData as String] != nil { return (errSecSuccess, item.data as CFData) }
                    var attributes: [String: Any] = [:]
                    if let generic = item.generic { attributes[kSecAttrGeneric as String] = generic }
                    return (errSecSuccess, attributes as CFDictionary)
                }
            },
            add: { [self] query in
                lock.withLock {
                    note("add", query)
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    guard items[account] == nil else { return errSecDuplicateItem }
                    items[account] = ((query[kSecValueData as String] as? Data) ?? Data(), query[kSecAttrGeneric as String] as? Data)
                    return errSecSuccess
                }
            },
            update: { [self] query, fields in
                lock.withLock {
                    note("update", query)
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    guard let item = items[account] else { return errSecItemNotFound }
                    items[account] = ((fields[kSecValueData as String] as? Data) ?? item.data,
                                      (fields[kSecAttrGeneric as String] as? Data) ?? item.generic)
                    return errSecSuccess
                }
            },
            delete: { [self] query in
                lock.withLock {
                    note("delete", query)
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    guard items.removeValue(forKey: account) != nil else { return errSecItemNotFound }
                    return errSecSuccess
                }
            },
            interactionAllowed: { [self] in (errSecSuccess, allowed) },
            setInteractionAllowed: { [self] value in lock.withLock { on = value }; return errSecSuccess })
    }

    func secret(_ account: String) -> KeychainSecret {
        KeychainSecret(service: "check.srtflow.connect", account: account, keychainName: "check", native: native)
    }
}

@MainActor
func runConnectKeychainChecks() async {
    await contentCheckedWrites()
    await contentCheckedPromote()
    await generationInsideTheJob()
    await tiersAndDialogs()
    await lockedProcess()
    await generationNamedByADelete()
    bundlelessProcess()
    // The install proof is never synchronised to other Macs (CONNECT0 R9): what `add` asks the keychain for, read as a value.
    let item = SkyStudioConnectInstall.secret.newItem("proof")
    check((item[kSecAttrSynchronizable as String] as? Bool) == false && item[kSecAttrService as String] as? String == SkyStudioKey.defaultService
          && item[kSecAttrAccount as String] as? String == "connect-install" && item[kSecValueData as String] as? Data == Data("proof".utf8),
          "the install proof is added under the key's own service as connect-install, never synchronised")
}

@MainActor
private func contentCheckedWrites() async {
    let keychain = ConnectKeychainStandIn()
    let daily = keychain.secret("daily"), candidate = keychain.secret("candidate")
    keychain.put("daily", "sk-old")
    keychain.clearLog()
    checkEqual(await candidate.save("C1", origin: nil, access: .silent, expecting: .absent), .saved, "a candidate is written where none is")
    keychain.clearLog()
    checkEqual(await candidate.save("C2", origin: nil, access: .silent, expecting: .absent), .stale, "never over another candidate")
    check(keychain.held("candidate") == "C1" && !keychain.events.contains { $0.hasPrefix("update") || $0.hasPrefix("add") },
          "refused with the item untouched and no write call at all: \(keychain.events)")
    checkEqual(await daily.remove(expecting: .of("sk-other"), access: .silent), .stale, "a delete naming another key is refused")
    checkEqual(keychain.held("daily"), "sk-old", "and the item is untouched (a key stored since is never deleted)")
    checkEqual(await daily.remove(expecting: .anything), .stale, "a delete always names what it deletes")
    checkEqual(await daily.remove(expecting: .of("sk-old"), access: .silent), .removed, "the very key named is deleted")
    check(keychain.held("daily") == nil, "gone")
    checkEqual(await daily.remove(expecting: .absent), .removed, "expected absent and absent: nothing to do")
    checkEqual(await daily.save("sk-paste", origin: .paste, access: .interactive, expecting: .anything), .saved, "a paste writes over anything")
    checkEqual(await daily.save("sk-late", origin: .paste, access: .silent, expecting: .absent), .stale,
               "a background write that expected no key never overwrites the paste")
    checkEqual(keychain.held("daily"), "sk-paste", "the paste stays")
    switch await daily.content(.silent) {
    case .content(let content): checkEqual(content, .of("sk-paste"), "what the item holds, as a write names it")
    default: check(false, "the content read answers")
    }
    checkEqual(await daily.readWithOrigin(.silent).1, .origin(.paste), "the key and its origin come from one job")
}

@MainActor
private func contentCheckedPromote() async {
    let keychain = ConnectKeychainStandIn()
    let daily = keychain.secret("daily"), candidate = keychain.secret("candidate")
    func reset(daily value: String?) { keychain.put("daily", value); keychain.put("candidate", "C") }
    reset(daily: "sk-old")
    checkEqual(await daily.promote("sk-new", expecting: .of("sk-old"), removing: candidate, candidateHolds: .of("C"), access: .silent),
               .promoted(candidateLeft: false), "promoted while the daily item still holds what the attempt began with")
    check(keychain.held("daily") == "sk-new" && keychain.held("candidate") == nil, "the key in, the candidate gone, in one job")
    checkEqual(await daily.readWithOrigin(.silent).1, .origin(.connect), "with the origin connect")
    reset(daily: "sk-pasted")
    checkEqual(await daily.promote("sk-new", expecting: .of("sk-old"), removing: candidate, candidateHolds: .of("C"), access: .silent),
               .stale, "a paste since the attempt began: never promoted over it")
    check(keychain.held("daily") == "sk-pasted" && keychain.held("candidate") == "C", "both items untouched")
    reset(daily: nil)
    checkEqual(await daily.promote("sk-new", expecting: .of("sk-old"), removing: candidate, candidateHolds: .of("C"), access: .silent),
               .stale, "a Disconnect since the attempt began (no daily key): never promoted")
    reset(daily: "sk-new")
    checkEqual(await daily.promote("sk-new", expecting: .of("sk-old"), removing: candidate, candidateHolds: .of("C"), access: .silent),
               .promoted(candidateLeft: false), "the daily item already holds this very key (its own promote): promoted, never stale")
    reset(daily: "sk-old")
    checkEqual(await daily.promote("sk-new", expecting: .of("sk-old"), removing: candidate, candidateHolds: .of("another"), access: .silent),
               .promoted(candidateLeft: true), "a candidate item holding something else is never deleted by it")
    checkEqual(keychain.held("candidate"), "C", "it stays")
}

/// The generation moves on inside the write's own job: a job queued right behind it already sees the new value.
@MainActor
private func generationInsideTheJob() async {
    let keychain = ConnectKeychainStandIn()
    let daily = keychain.secret("daily")
    let generation = KeychainGeneration()
    final class Seen: @unchecked Sendable { var value = -1 }
    let seen = Seen()
    let probe = KeychainSecret(service: "check.srtflow.connect", account: "probe", keychainName: "check", native: KeychainNative(
        copyMatching: { _ in seen.value = generation.current; return (errSecItemNotFound, nil) },
        add: { _ in errSecSuccess }, update: { _, _ in errSecSuccess }, delete: { _ in errSecSuccess },
        interactionAllowed: { (errSecSuccess, true) }, setInteractionAllowed: { _ in errSecSuccess }))
    async let write = daily.save("sk-a", origin: .paste, access: .silent, expecting: .anything, advancing: generation)
    try? await Task.sleep(for: .milliseconds(1))
    async let next = probe.exists()
    _ = await (write, next)
    checkEqual(seen.value, 1, "the job queued behind the write saw the generation it advanced (inside that job, not after it)")
    checkEqual(await daily.remove(expecting: .of("sk-b"), advancing: generation), .stale, "a refused delete")
    checkEqual(generation.current, 1, "advances nothing")
}

/// Every native call in its tier (Codex on PR #604 round 1, finding 6): a background delete or promote switches the process's
/// interaction off around its calls and puts it back; only the user's interactive calls may ask, and only they count in
/// KeychainDialogs while they run (round 2, finding 8).
@MainActor
private func tiersAndDialogs() async {
    let keychain = ConnectKeychainStandIn()
    let daily = keychain.secret("daily"), candidate = keychain.secret("candidate")
    keychain.put("daily", "sk-old")
    keychain.put("candidate", "C")
    _ = await daily.promote("sk-new", expecting: .of("sk-old"), removing: candidate, candidateHolds: .of("C"), access: .silent)
    _ = await daily.remove(expecting: .of("sk-new"), access: .interactive)
    checkEqual(keychain.events, [
        "read daily allowed=false dialog=false", "update daily allowed=false dialog=false",
        "read candidate allowed=false dialog=false", "delete candidate allowed=false dialog=false",
        "read daily allowed=true dialog=true", "delete daily allowed=true dialog=true"
    ], "a background promote's checks, write and candidate delete run silently; the user's delete may ask and counts as a dialog")
    check(keychain.allowed && !KeychainDialogs.mayBeOpen, "the process's own setting is put back, and no dialog is counted after")
}

/// Once this check process locked the keychain (its first statement), nothing reaches the real one (Codex on PR #604 round 2,
/// finding 7): a KeychainSecret without a stand-in uses the lock (reads find nothing, writes fail, each counted).
@MainActor
private func lockedProcess() async {
    let before = KeychainNative.lockedCalls.count
    // The lock proof (the one KeychainSecret in checks without its own stand-in: checks/keychain-unreachable-from-checks.sh allows it
    // here only): a test service, so even a regressed lock could never touch the user's items.
    let unbound = KeychainSecret(service: "check.srtflow.never-written", account: "locked", keychainName: "never written", native: nil)
    let read = await unbound.read(.silent)
    let saved = await unbound.save("sk-x", origin: .paste, access: .silent, expecting: .anything)
    check(read == .missing && saved == .failed(errSecNotAvailable), "a KeychainSecret without a stand-in reaches only the lock")
    check(KeychainNative.lockedCalls.count >= before + 2, "and the lock counted its calls (nothing reached the keychain)")
}

/// Codex on PR #604 round 3, finding 3: the launch's retry names the generation it read with the mark; a write since — the very same
/// key re-pasted too — makes the delete refuse, the item untouched; a paste's own step (the mark dropped) runs in its job, before
/// the generation moves, and only once the item is written.
@MainActor
private func generationNamedByADelete() async {
    let keychain = ConnectKeychainStandIn()
    let daily = keychain.secret("daily")
    let generation = KeychainGeneration()
    keychain.put("daily", "sk-a")
    let read = generation.current
    final class Seen: @unchecked Sendable { var values: [Int] = [] }
    let seen = Seen()
    let saved = await daily.save("sk-a", origin: .paste, access: .silent, expecting: .anything, advancing: generation,
                                 written: { seen.values.append(generation.current) })
    check(saved == .saved && seen.values == [read] && generation.current == read + 1,
          "a paste's own step runs in its job once the item is written, before the generation moves: \(seen.values)")
    keychain.clearLog()
    checkEqual(await daily.remove(expecting: .of("sk-a"), advancing: generation, since: read), .stale,
               "a delete naming the generation before a write refuses, though the item holds the same key again")
    check(keychain.held("daily") == "sk-a" && !keychain.events.contains { $0.hasPrefix("delete") }, "and never reaches the item's delete")
    checkEqual(await daily.remove(expecting: .of("sk-a"), advancing: generation, since: generation.current), .removed,
               "named at the current generation, it deletes")
    let refused = await daily.save("sk-b", origin: .paste, access: .silent, expecting: .of("sk-z"), advancing: generation,
                                   written: { seen.values.append(-1) })
    check(refused == .stale && seen.values == [read], "a write that does not happen runs no step of its own")
}

/// Codex on PR #604 round 3, finding 6: a process without a bundle identifier (the bare SwiftPM App a perf run starts) is never
/// handed the real keychain, whatever is passed; the lock and a stand-in decide as before.
@MainActor
private func bundlelessProcess() {
    let standIn = ConnectKeychainStandIn().native
    checkEqual(KeychainNative.choice(own: nil, locked: false, bundled: false), .refused, "no bundle id: refused, never the real keychain")
    checkEqual(KeychainNative.choice(own: nil, locked: false, bundled: true), .system, "a bundled App: the real keychain")
    checkEqual(KeychainNative.choice(own: nil, locked: true, bundled: true), .locked, "a locked check: the lock")
    checkEqual(KeychainNative.choice(own: standIn, locked: true, bundled: false), .own, "a check's own stand-in: as given")
    check(Bundle.main.bundleIdentifier == nil && !KeychainNative.layer(nil).reachesKeychain,
          "this check process has no bundle id and is handed no real keychain")
}
