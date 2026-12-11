import Foundation
import Security

// MARK: - The keychain's native calls, behind one boundary
//
// What this owns: the only place SkyCut calls the macOS keychain (SecItem* and the process's interaction switch), so a check can
// put a stand-in at that boundary. `system` is the real keychain. `lockForChecks()` — the first thing every in-process check binary
// does (checks/keychain-unreachable-from-checks.sh) — replaces it for the whole process with a refusal that never reaches the
// keychain: reads find nothing, writes and deletes fail. So a check that forgets an injection, or whose guard under test regresses,
// can never read or write the user's keychain (Codex on PR #604, the guard finding). Only scripts/check-keychain.sh, run by hand,
// uses the real keychain on purpose.
// Not this file: what the calls mean (KeychainSecret), when they run (KeychainSecretExecutor).

struct KeychainNative: Sendable {
    var copyMatching: @Sendable (_ query: [String: Any]) -> (OSStatus, CFTypeRef?)
    var add: @Sendable (_ query: [String: Any]) -> OSStatus
    var update: @Sendable (_ query: [String: Any], _ fields: [String: Any]) -> OSStatus
    var delete: @Sendable (_ query: [String: Any]) -> OSStatus
    var interactionAllowed: @Sendable () -> (OSStatus, Bool)
    var setInteractionAllowed: @Sendable (Bool) -> OSStatus

    /// The real keychain.
    static let system = KeychainNative(
        copyMatching: { query in
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result)
        },
        add: { SecItemAdd($0 as CFDictionary, nil) },
        update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
        delete: { SecItemDelete($0 as CFDictionary) },
        interactionAllowed: {
            var allowed = DarwinBoolean(true)
            let status = SecKeychainGetUserInteractionAllowed(&allowed)
            return (status, allowed.boolValue)
        },
        setInteractionAllowed: { SecKeychainSetUserInteractionAllowed($0) })

    /// Never the keychain: reads find nothing (`errSecItemNotFound`), writes and deletes fail (`errSecNotAvailable`); every call
    /// counted in `calls`.
    static func refusing(_ calls: KeychainNativeCalls) -> KeychainNative {
        KeychainNative(
            copyMatching: { _ in calls.note(); return (errSecItemNotFound, nil) },
            add: { _ in calls.note(); return errSecNotAvailable },
            update: { _, _ in calls.note(); return errSecNotAvailable },
            delete: { _ in calls.note(); return errSecNotAvailable },
            interactionAllowed: { (errSecSuccess, false) },
            setInteractionAllowed: { _ in errSecSuccess })
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var locked: KeychainNative?
    /// Calls that reached the lock instead of the keychain (in a check process).
    static let lockedCalls = KeychainNativeCalls()

    /// What KeychainSecret uses when it was not given its own: the real keychain, or the lock once a check took it.
    static var active: KeychainNative { lock.withLock { locked ?? system } }

    /// For in-process checks, before anything else: the real keychain is unreachable from here on, for the whole process.
    static func lockForChecks() {
        lock.withLock { locked = refusing(lockedCalls) }
    }
}

/// A thread-safe count of native calls (the check lock's, or a check's stand-in).
final class KeychainNativeCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func note() { lock.withLock { value += 1 } }
}
