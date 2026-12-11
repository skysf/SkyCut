import Foundation

// MARK: - One-click Connect: Disconnect's daily-key half
//
// What this owns (CONNECT0 Revision 2 §5; Codex on PR #604, round 1 findings 3 and 5, round 2 findings 3 and 8): the daily key the
// user clicked Disconnect for, bound at the click — the key and its origin read together in one keychain job (the user clicked:
// the keychain may ask, and AI calls hear the keychain reason meanwhile) — so nothing done later (a paste meanwhile, the revoke's
// slow answer) can delete a key stored since: a Connect key revoked in Sky Studio with its own Bearer, then the item deleted only
// while it still holds that key (checked in the delete's own keychain job); a pasted or legacy key deleted here only. A refused
// delete is remembered by the key's SHA-256 (the launch retries that key only). The line said after it; a revoke Sky Studio did
// not confirm is reported for its own line.
// Not this file: the candidate half (the resolver resolves it first), the account's delete (SkyStudioAccount).

@MainActor
struct SkyStudioConnectDisconnect {
    let account: any SkyStudioConnectAccount
    let services: SkyStudioConnectServices

    struct Result {
        var note: SkyStudioDisconnectNote?
        /// The daily key's item is gone from this Mac (a refused delete keeps it, out of use).
        var removed: Bool
        /// The daily key's revoke Sky Studio did not confirm: remembered and said until a later connection.
        var revokeUnconfirmed: Bool
    }

    func run() async -> Result {
        let (read, origin) = await services.readKeyAndOrigin()   // one job: the key and the origin of one item
        var revoke: SkyStudioConnectRevoke?
        if origin == .origin(.connect) {
            if case .key(let key) = read { revoke = await services.api.revokeConnectKey(key) } else { revoke = .unreachable }
        }
        await SkyStudioConnectDisconnect.settled(account, pause: services.pause)
        var expected: KeychainSecret.Content?
        var mark: String?
        switch read {
        case .key(let key):
            expected = .of(key)
            mark = SkyStudioConnectFlow.keyMark(key)
        case .missing:
            expected = .absent
        case .needsPermission, .slow, .failed:
            break   // which key it is cannot be told: kept out of use, never deleted unverified
        }
        let removed = await account.removeStoredKey(expected: expected, mark: mark)
        return Result(note: SkyStudioDisconnectNote(origin: origin, revoke: revoke, removed: removed), removed: removed == .removed,
                      revokeUnconfirmed: SkyStudioDisconnectNote.unconfirmed(revoke))
    }

    /// A committed candidate nobody wants (Disconnect, a paste, a superseded promote): revoked with its own Bearer; a revoke Sky
    /// Studio does not confirm is remembered, so Settings says it (with Open Sky Studio) until a later connection revokes it.
    static func revokeCommitted(_ key: String, services: SkyStudioConnectServices) async -> SkyStudioConnectRevoke {
        let revoke = await services.api.revokeConnectKey(key)
        if !revoke.stopped { services.intents.setRevokeUnconfirmed(true) }
        return revoke
    }

    /// Before a promote or a delete: other account work in flight (an ask, Allow, the launch's look) ends first, waited for here and
    /// never in the account (FREE1 round 5: no account waits), at most a minute.
    static func settled(_ account: any SkyStudioConnectAccount, pause: (TimeInterval) async -> Void) async {
        var waited = 0
        while account.isBusy, waited < 120 {
            waited += 1
            await pause(0.5)
        }
    }
}
