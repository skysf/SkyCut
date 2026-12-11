import Foundation
import Security

// MARK: - This SkyCut's install credential for Connect
//
// What this owns (CONNECT0 Revision 1 §2.2, F4): 32 random bytes (base64url, 43 characters) made once per SkyCut install, which
// is a bundle id × a macOS user, and kept in its own keychain item beside the key: service `<bundle id>.skystudio`, account
// `connect-install` (identity-class names, never renamed: docs/architecture/product-name.md, checks/product-name.sh).
// connect/start sends it; Sky Studio keeps only its SHA-256, and a confirm replaces an older Connect key only for the same Mac
// and the same credential, so knowing a key's public fields (Mac hash, name) never lets anyone revoke a key. It stays through
// Disconnect (the next connect then replaces this install's old key); SkyCut Beta, another macOS user or another Mac has its own.
// Never in UserDefaults, a log or a request other than connect/start.
// Read silently first; only because the user just clicked Connect may the keychain ask (KeychainSecretCache.key, as Allow… does).
// Not this file: when it is sent (SkyStudioConnect), the native keychain calls (KeychainSecret).

enum SkyStudioConnectInstall {
    static let account = "connect-install"
    static let secret = KeychainSecret(service: SkyStudioKey.defaultService, account: account, keychainName: "SkyCut Sky Studio install")
    /// Its own cache: one read per run, the silent read's 3 s bound, the interactive read only from a click.
    static let cache = KeychainSecretCache(secret)

    enum Answer: Equatable, Sendable {
        case proof(String)
        /// The keychain refused to read or keep it (its status): nothing is started.
        case refused(Int32)
    }

    /// How a new credential is written (checks inject a fake; the App writes the item, silently first).
    typealias Writer = @Sendable (String, KeychainSecret.Access) async -> KeychainSecret.SaveResult

    /// The credential: the stored one, or a new one made and stored the first time (or when the stored text is not one SkyCut made).
    static func proof(cache: KeychainSecretCache = cache,
                      write: Writer = { await secret.save($0, origin: nil, access: $1) }) async -> Answer {
        switch await cache.key() {
        case .key(let value) where isWellFormed(value):
            return .proof(value)
        case .key, .missing:
            guard let made = SkyStudioConnectFlow.randomBase64URL(byteCount: 32) else { return .refused(errSecAllocate) }
            var saved = await write(made, .silent)
            if saved == .needsPermission { saved = await write(made, .interactive) }
            switch saved {
            case .saved:
                await cache.remember(made)
                return .proof(made)
            case .needsPermission: return .refused(errSecInteractionNotAllowed)
            case .failed(let status): return .refused(status)
            }
        case .needsPermission, .slow:
            return .refused(errSecInteractionNotAllowed)
        case .failed(let status):
            return .refused(status)
        }
    }

    /// 32 bytes as base64url without padding: exactly 43 URL-safe characters.
    static func isWellFormed(_ text: String) -> Bool {
        text.count == 43 && SkyStudioConnectFlow.isToken(text, length: 43...43)
    }
}
