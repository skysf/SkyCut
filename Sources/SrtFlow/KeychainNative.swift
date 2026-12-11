import Foundation
import Security

// MARK: - The keychain's native calls, behind one boundary
//
// What this owns: the only place SkyCut calls the macOS keychain (SecItem* and the process's interaction switch), so a check can
// put a stand-in at that boundary. The real keychain (`system`) is private to this file: nothing else can name it, so nothing can
// pass it in by hand. `lockForChecks()` — the first statement of every in-process check binary (checks/keychain-unreachable-from-
// checks.sh) — replaces it for the whole process with a refusal that never reaches the keychain: reads find nothing, writes and
// deletes fail. Once it has run, the real keychain cannot be selected in that process at all (Codex on PR #604 round 2, finding 7):
// `layer(_:)` answers the lock whenever a caller would otherwise get the real keychain, whatever it passed; only a check's own
// stand-in (built from closures here or in a check, never reaching the keychain) is used as given. So a check that forgets an
// injection, or whose guard under test regresses, can never read or write the user's keychain. Only scripts/check-keychain.sh,
// run by hand, uses the real keychain on purpose (it never locks).
// Not this file: what the calls mean (KeychainSecret), when they run (KeychainSecretExecutor).

struct KeychainNative: Sendable {
    var copyMatching: @Sendable (_ query: [String: Any]) -> (OSStatus, CFTypeRef?)
    var add: @Sendable (_ query: [String: Any]) -> OSStatus
    var update: @Sendable (_ query: [String: Any], _ fields: [String: Any]) -> OSStatus
    var delete: @Sendable (_ query: [String: Any]) -> OSStatus
    var interactionAllowed: @Sendable () -> (OSStatus, Bool)
    var setInteractionAllowed: @Sendable (Bool) -> OSStatus
    /// True only for the real keychain (made below, nowhere else).
    private(set) var reachesKeychain = false

    /// A stand-in: never the keychain.
    init(copyMatching: @escaping @Sendable (_ query: [String: Any]) -> (OSStatus, CFTypeRef?),
         add: @escaping @Sendable (_ query: [String: Any]) -> OSStatus,
         update: @escaping @Sendable (_ query: [String: Any], _ fields: [String: Any]) -> OSStatus,
         delete: @escaping @Sendable (_ query: [String: Any]) -> OSStatus,
         interactionAllowed: @escaping @Sendable () -> (OSStatus, Bool),
         setInteractionAllowed: @escaping @Sendable (Bool) -> OSStatus) {
        self.copyMatching = copyMatching
        self.add = add
        self.update = update
        self.delete = delete
        self.interactionAllowed = interactionAllowed
        self.setInteractionAllowed = setInteractionAllowed
    }

    /// The real keychain: private, so only `layer(_:)` hands it out (and never once a check has locked).
    private static let system: KeychainNative = {
        var native = KeychainNative(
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
        native.reachesKeychain = true
        return native
    }()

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
    static var active: KeychainNative { layer(nil) }

    /// The native calls a KeychainSecret makes: its own stand-in when given one; otherwise the real keychain — unless this process
    /// locked it, and then the lock, whatever was passed (an explicit real keychain never wins over the lock).
    static func layer(_ own: KeychainNative?) -> KeychainNative {
        lock.withLock {
            guard let locked else { return own ?? system }
            guard let own, !own.reachesKeychain else { return locked }
            return own
        }
    }

    /// For in-process checks, as their first statement: the real keychain is unreachable from here on, for the whole process.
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
