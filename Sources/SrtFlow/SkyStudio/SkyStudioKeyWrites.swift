import Foundation

// MARK: - The daily Sky Studio key's writes
//
// What this owns (CONNECT0 Revision 2 §5; Codex on PR #604 round 2): the three writes of the daily `api-key` item — a paste (origin
// paste, over whatever is stored: the user's newest action), a promote (the confirmed Connect key with origin connect, deleting
// the candidate item in the same executor job, only while the daily item still holds what it held when the attempt began) and a
// delete in the access tier given (silent in the background, interactive only from the user's click), only while the item holds
// the content named — each checked and done in one executor job, the key generation advanced in that job — and what the item holds
// now (an attempt's start records it). The keychain in the App; checks replace them (`SkyStudioKey.writes`) before the account
// first writes, so they never touch the user's keychain.
// Not this file: when the account writes (SkyStudioAccount), the native calls (KeychainSecret).

struct SkyStudioKeyWrites: Sendable {
    var save: @Sendable (String, KeychainSecret.Origin, KeychainSecret.Access, KeychainSecret.Content) async -> KeychainSecret.SaveResult
    /// The key, what the daily item must still hold, what the candidate item holds (deleted only then), the access.
    var promote: @Sendable (String, KeychainSecret.Content, KeychainSecret.Content, KeychainSecret.Access) async -> KeychainSecret.PromoteResult
    var remove: @Sendable (KeychainSecret.Content, KeychainSecret.Access) async -> KeychainSecret.RemoveResult
    var content: @Sendable (KeychainSecret.Access) async -> KeychainSecret.ContentRead

    static let keychain = SkyStudioKeyWrites(
        save: { await SkyStudioKey.secret.save($0, origin: $1, access: $2, expecting: $3, advancing: SkyStudioKey.generation) },
        promote: { key, daily, candidate, access in
            await SkyStudioKey.secret.promote(key, expecting: daily, removing: SkyStudioConnectCandidateItem.secret,
                                              candidateHolds: candidate, access: access, advancing: SkyStudioKey.generation)
        },
        remove: { await SkyStudioKey.secret.remove(expecting: $0, access: $1, advancing: SkyStudioKey.generation) },
        content: { await SkyStudioKey.secret.content($0) }
    )
}

extension SkyStudioKey {
    /// Checks replace this before the account first writes (checks/ExportProfile/ConnectAccountChecks.swift).
    @MainActor static var writes = SkyStudioKeyWrites.keychain
}
