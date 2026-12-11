import Foundation
import Security

// MARK: - This SkyCut's install proof for Connect
//
// What this owns (CONNECT0 Revision 2 §2.2, §5, R9): 32 random bytes (base64url, 43 characters) made once per SkyCut install — a
// macOS user × a bundle id × this Mac — kept as the JSON record `{proof, uid, bundle_id, created_at}` in its own keychain item beside
// the key (service `<bundle id>.skystudio`, account `connect-install`; identity-class names, never renamed: checks/product-name.sh),
// never synchronised. connect/start sends the proof; Sky Studio keeps only its SHA-256, and a confirm replaces an older Connect key
// only for the same Mac and the same proof, so knowing a key's public fields never lets anyone revoke a key. It stays through
// Disconnect (the next connect replaces this install's old key).
// Made only when the item is absent: `add` (never an update), and when another writer was first, its value is read back and used.
// A read the keychain answers `needsPermission` goes the user's click path (the click on Connect lets the keychain ask, as Allow…
// does); a read that times out says try again and never makes a new proof; a damaged record, or one that names another macOS user
// or another app, is replaced (that proof's older Connect keys are then managed in Sky Studio's window). Restored on the same Mac
// for the same user and app it continues; on another Mac the Mac hash differs anyway.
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
        /// The keychain did not answer in time: try again (never a new proof for it).
        case slow
    }

    /// The stored record. `uid` and `bundle_id` tie it to this macOS user and this app.
    struct Record: Codable, Equatable, Sendable {
        var proof: String
        var uid: UInt32
        var bundleID: String
        var createdAt: Date

        enum CodingKeys: String, CodingKey {
            case proof, uid
            case bundleID = "bundle_id"
            case createdAt = "created_at"
        }
    }

    /// Who this install is (checks pass their own): the macOS user and the identity the key's own service is named after
    /// (`SkyStudioKey.defaultService` without its suffix), so a proof always matches the service it is kept under.
    struct Owner: Equatable, Sendable {
        var uid: UInt32
        var bundleID: String
        static var current: Owner {
            Owner(uid: getuid(), bundleID: String(SkyStudioKey.defaultService.dropLast(".skystudio".count)))
        }
    }

    /// How the record is written: `add` for a new one (the first writer wins), a replacing save for a damaged or foreign one —
    /// only while the item still holds the record that was read (checked in the write's own keychain job).
    struct Store: Sendable {
        var add: @Sendable (String, KeychainSecret.Access) async -> KeychainSecret.AddResult
        var replace: @Sendable (String, KeychainSecret.Content, KeychainSecret.Access) async -> KeychainSecret.SaveResult
        static let keychain = Store(add: { await secret.add($0, access: $1) },
                                    replace: { await secret.save($0, origin: nil, access: $2, expecting: $1) })
    }

    /// The proof: the stored one, or a new one the first time. Silent first; the keychain may ask only because the user clicked.
    static func proof(cache: KeychainSecretCache = cache, store: Store = .keychain, owner: Owner = .current, now: Date = Date()) async -> Answer {
        var read = await cache.keyWithoutPrompt()
        if read == .needsPermission { read = await cache.key() }
        switch read {
        case .key(let text):
            if let proof = proof(in: text, owner: owner) { return .proof(proof) }
            return await make(cache: cache, owner: owner, now: now) { added(await store.replace($0, .of(text), $1)) }
        case .missing:
            return await make(cache: cache, owner: owner, now: now) { await store.add($0, $1) }
        case .slow:
            return .slow
        case .needsPermission:
            return .refused(errSecAuthFailed)
        case .failed(let status):
            return .refused(status)
        }
    }

    /// A new record, written silently first and then (the user clicked) letting the keychain ask; another writer first: its value.
    private static func make(cache: KeychainSecretCache, owner: Owner, now: Date,
                             write: (String, KeychainSecret.Access) async -> KeychainSecret.AddResult) async -> Answer {
        guard let value = SkyStudioConnectFlow.randomBase64URL(byteCount: 32),
              let text = encoded(Record(proof: value, uid: owner.uid, bundleID: owner.bundleID, createdAt: now)) else {
            return .refused(errSecAllocate)
        }
        var written = await write(text, .silent)
        if written == .needsPermission { written = await write(text, .interactive) }
        switch written {
        case .added:
            await cache.remember(text)
            return .proof(value)
        case .duplicate:
            // Another writer made it first: use theirs (read back, never overwritten).
            if case .key(let winner) = await cache.keyWithoutPrompt(), let proof = proof(in: winner, owner: owner) { return .proof(proof) }
            return .refused(errSecDuplicateItem)
        case .needsPermission:
            return .refused(errSecInteractionNotAllowed)
        case .failed(let status):
            return .refused(status)
        }
    }

    /// A replacing save read as an add (a damaged or foreign record is replaced, never kept).
    private static func added(_ saved: KeychainSecret.SaveResult) -> KeychainSecret.AddResult {
        switch saved {
        case .saved: return .added
        case .needsPermission: return .needsPermission
        case .stale: return .failed(errSecIO)
        case .failed(let status): return .failed(status)
        }
    }

    /// The proof in a stored record, when the record is whole and this user's and this app's.
    static func proof(in text: String, owner: Owner) -> String? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let record = try? decoder.decode(Record.self, from: Data(text.utf8)), isWellFormed(record.proof),
              record.uid == owner.uid, record.bundleID == owner.bundleID else { return nil }
        return record.proof
    }

    static func encoded(_ record: Record) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(record)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// 32 bytes as base64url without padding: exactly 43 URL-safe characters.
    static func isWellFormed(_ text: String) -> Bool {
        SkyStudioConnectFlow.isToken(text, length: 43...43)
    }
}
