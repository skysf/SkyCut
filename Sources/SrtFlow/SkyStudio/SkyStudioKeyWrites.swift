import Foundation

// MARK: - The daily Sky Studio key's writes
//
// What this owns (CONNECT0 Revision 2 §5): the three writes of the daily `api-key` item — a paste (origin paste), a promote (the
// confirmed Connect key with origin connect, deleting the candidate item in the same executor job) and a delete in the access tier
// given (silent in the background, interactive only from the user's click) — each carrying the account generation it expects
// (refused as stale once the account moved on). The keychain in the App; checks replace them
// (`SkyStudioKey.writes`) before the account first writes, so they never touch the user's keychain.
// Not this file: when the account writes (SkyStudioAccount), the native calls (KeychainSecret).

struct SkyStudioKeyWrites: Sendable {
    var save: @Sendable (String, KeychainSecret.Origin, KeychainSecret.Access, KeychainSecret.Expectation) async -> KeychainSecret.SaveResult
    var promote: @Sendable (String, KeychainSecret.Access, KeychainSecret.Expectation) async -> KeychainSecret.SaveResult
    var remove: @Sendable (KeychainSecret.Expectation, KeychainSecret.Access) async -> KeychainSecret.RemoveResult

    static let keychain = SkyStudioKeyWrites(
        save: { await SkyStudioKey.secret.save($0, origin: $1, access: $2, expecting: $3) },
        promote: { await SkyStudioKey.secret.promote($0, removing: SkyStudioConnectCandidateItem.secret, access: $1, expecting: $2) },
        remove: { await SkyStudioKey.secret.remove(expecting: $0, access: $1) }
    )
}

extension SkyStudioKey {
    /// Checks replace this before the account first writes (checks/ExportProfile/ConnectAccountChecks.swift).
    @MainActor static var writes = SkyStudioKeyWrites.keychain
}
