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
// injection, or whose guard under test regresses, can never read or write the user's keychain. A process without a bundle
// identifier never reaches it either (round 3, finding 6): its services would fall back to the installed SkyCut's names, and the
// bare SwiftPM App a perf run starts is such a process — it simply has no key. Only scripts/check-keychain.sh, run by hand (with
// its own embedded bundle id), uses the real keychain on purpose (it never locks).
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

    /// Which native calls `layer(_:)` hands out (pure, so a check can ask without ever being handed the real keychain).
    enum Choice: Equatable, Sendable { case own, locked, system, refused }

    /// A check's own stand-in as given; else the lock once the process took it; else the real keychain — only for a process with a
    /// bundle identifier (without one, a refusal: Codex on PR #604 round 3, finding 6).
    static func choice(own: KeychainNative?, locked: Bool, bundled: Bool) -> Choice {
        if let own, !own.reachesKeychain { return .own }
        if locked { return .locked }
        return bundled ? .system : .refused
    }

    private static let bundled = Bundle.main.bundleIdentifier != nil
    private static let bundleless = refusing(KeychainNativeCalls())

    /// The native calls a KeychainSecret makes (an explicit real keychain never wins over the lock or a missing bundle id).
    static func layer(_ own: KeychainNative?) -> KeychainNative {
        lock.withLock {
            switch choice(own: own, locked: locked != nil, bundled: bundled) {
            case .own: return own ?? bundleless
            case .locked: return locked ?? bundleless
            case .system: return system
            case .refused: return bundleless
            }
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
