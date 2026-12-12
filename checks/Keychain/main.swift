import Foundation
import Security

// KeychainSecret 对真的钥匙串走一遍（本机手动，不在 check-all 里）：存 → 有 → 静默读到 → 换一把 → 读到新的 → 删 → 没有；then
// Connect's executor jobs (origin, add, promote, legacy origin, content-checked writes and deletes), silently.
// 用一个专门的服务名（`check.srtflow.keychain.<pid>`），跑完一定删掉；同一个进程建的项自己读不弹授权框。
// 不验「别的签名读要弹框」那一半：那要两个不同签名的进程，靠 docs/architecture/sky-studio-account.md 的人工清单和 2026-09-29 的探针。

var failures = 0
var checks = 0
func check(_ condition: Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition { failures += 1; print("FAIL [line \(line)] \(message)") }
}

// Its own bundle id, embedded by scripts/check-keychain.sh: without one the process never reaches the keychain (KeychainNative).
guard Bundle.main.bundleIdentifier == "com.srtflow.SrtFlow.keychaincheck" else {
    print("FAIL: no embedded bundle id (\(Bundle.main.bundleIdentifier ?? "none")): a process without one never reaches the keychain")
    exit(1)
}
let service = "check.srtflow.keychain.\(getpid())"
let first = "sk-" + String(repeating: "A", count: 43)
let second = "sk-" + String(repeating: "B", count: 43)
let secret = KeychainSecret(service: service, account: "api-key", keychainName: "SkyCut keychain regression")
// 整段真钥匙串检查禁用交互；绝不运行会弹框的变体，失败直接报状态码。
let disabled = await KeychainSecretExecutor.run {
    var previous = DarwinBoolean(true)
    let status = SecKeychainGetUserInteractionAllowed(&previous)
    return (status == 0 ? SecKeychainSetUserInteractionAllowed(false) : status, previous.boolValue)
}
guard disabled.0 == errSecSuccess else { print("Keychain status: \(disabled.0)"); exit(1) }


check(!(await secret.exists()), "nothing stored yet")
check(await secret.read(.silent) == .missing, "a missing key reads as missing")
do {
    try await secret.save(SkyStudioKey.normalized("Bearer \(first)\n")!)   // 粘进来带前缀和换行
} catch {
    check(false, "saving failed: \(error)")
}
check(await secret.exists(), "the key is there after saving")
check(await secret.read(.silent) == .key(first), "the key reads back (tidied), silently")
do { try await secret.save(second) } catch { check(false, "replacing failed: \(error)") }
check(await secret.read(.silent) == .key(second), "a second save replaces the key")
do { try await secret.delete() } catch { check(false, "deleting failed: \(error)") }
check(!(await secret.exists()), "the key is gone after deleting")
check(await secret.read(.silent) == .missing, "and reads as missing")
do { try await secret.delete() } catch { check(false, "deleting nothing is not an error: \(error)") }
check(SkyStudioKey.normalized("nope") == nil, "a bad key is refused before storage")
check(!(await secret.exists()), "a refused key stores nothing")

// The executor jobs Connect added (PR #604, review round 2), all silent, on the same dedicated service: the origin attribute
// through SecItemAdd and SecItemUpdate, `add` (never synchronised; a duplicate reads back the first writer), promote, storedOrigin
// for a legacy item, and the content-checked write and delete (a match acts; a mismatch is refused with the item untouched).
let daily = KeychainSecret(service: service, account: "api-key", keychainName: "SkyCut keychain regression")
let candidate = KeychainSecret(service: service, account: "connect-candidate", keychainName: "SkyCut keychain regression")
let install = KeychainSecret(service: service, account: "connect-install", keychainName: "SkyCut keychain regression")
check(await daily.save(first, origin: .connect, access: .silent, expecting: .absent) == .saved, "a new item with its origin (SecItemAdd)")
check(await daily.storedOrigin() == .origin(.connect), "the origin reads back from the attributes")
check(await daily.save(second, origin: .paste, access: .silent, expecting: .of(first)) == .saved, "an update naming what it replaces")
check(await daily.storedOrigin() == .origin(.paste), "the origin changes with the update (SecItemUpdate)")
let together = await daily.readWithOrigin(.silent)
check(together.0 == .key(second) && together.1 == .origin(.paste), "the key and its origin from one job")
check(await daily.content(.silent) == .content(.of(second)), "the content as a write names it")
check(await daily.save("sk-" + String(repeating: "W", count: 43), origin: .paste, access: .silent, expecting: .of(first)) == .stale,
      "a write naming another content is refused")
check(await daily.read(.silent) == .key(second), "and the item is untouched")
check(await daily.remove(expecting: .of(first), access: .silent) == .stale, "a delete naming another content is refused")
check(await daily.read(.silent) == .key(second), "and the item is still there")
check(await daily.save(first, origin: nil, access: .silent, expecting: .absent) == .stale, "a write expecting no item never overwrites one")

check(await candidate.save("C", origin: nil, access: .silent, expecting: .absent) == .saved, "a candidate where none is")
check(await daily.promote(first, expecting: .of("sk-other"), removing: candidate, candidateHolds: .of("C"), access: .silent) == .stale,
      "promote refused while the daily item holds something else than the attempt began with")
let dailyAfterStale = await daily.read(.silent), candidateAfterStale = await candidate.read(.silent)
check(dailyAfterStale == .key(second) && candidateAfterStale == .key("C"), "both items untouched")
check(await daily.promote(first, expecting: .of(second), removing: candidate, candidateHolds: .of("C"), access: .silent)
      == .promoted(candidateLeft: false), "promote: the key in, the candidate deleted, one job")
let promotedRead = await daily.read(.silent), promotedOrigin = await daily.storedOrigin()
check(promotedRead == .key(first) && promotedOrigin == .origin(.connect), "the promoted key, origin connect")
check(await candidate.read(.silent) == .missing, "the candidate item is gone")
check(await daily.promote(first, expecting: .of(second), removing: candidate, candidateHolds: .absent, access: .silent)
      == .promoted(candidateLeft: false), "a repeated promote of the same key: promoted again, never stale")
check(await daily.remove(expecting: .of(first), access: .silent) == .removed, "a delete naming the key deletes it")
check(await daily.read(.silent) == .missing, "gone")

check(await install.add("proof-1", access: .silent) == .added, "add makes a new item")
check(await install.add("proof-2", access: .silent) == .duplicate, "a second add is a duplicate, never an update")
check(await install.read(.silent) == .key("proof-1"), "the first writer's value stays")
let synchronised: OSStatus = await KeychainSecretExecutor.run {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: "connect-install", kSecAttrSynchronizable as String: true,
                                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
    return SecItemCopyMatching(query as CFDictionary, nil)
}
check(synchronised == errSecItemNotFound, "the install proof is never synchronised (no synchronisable item: \(synchronised))")
let legacy: OSStatus = await KeychainSecretExecutor.run {
    let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                              kSecAttrAccount as String: "api-key", kSecValueData as String: Data(second.utf8)]
    return SecItemAdd(add as CFDictionary, nil)
}
let legacyOrigin = await daily.storedOrigin()
check(legacy == errSecSuccess && legacyOrigin == .legacy, "an item without the origin attribute reads as legacy")

for item in [daily, candidate, install] { try? await item.delete() }
let restored = await KeychainSecretExecutor.run { SecKeychainSetUserInteractionAllowed(disabled.1) }
check(restored == errSecSuccess, "restore the process interaction setting")

if failures > 0 {
    print("✗ \(failures) of \(checks) keychain checks failed.")
    exit(1)
}
print("All \(checks) keychain checks passed.")
