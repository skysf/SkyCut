import Foundation

// MARK: - One-click Connect: Disconnect's daily-key half
//
// What this owns (CONNECT0 Revision 2 §5; Codex on PR #604, findings 3 and 5): the daily key the user clicked Disconnect for, bound
// at the click — its generation, its origin and the key itself read together — so nothing done later (a paste meanwhile, the
// revoke's slow answer) can delete a key stored since: a Connect key revoked in Sky Studio with its own Bearer, then the item
// deleted only while that generation still holds; a pasted or legacy key deleted here only. A refused delete is remembered by the
// key's SHA-256 (the launch retries that key only). The line said after it, with a committed candidate's own revoke counted in.
// Not this file: the candidate half (SkyStudioConnect resolves it first), the account's delete (SkyStudioAccount).

@MainActor
struct SkyStudioConnectDisconnect {
    let account: any SkyStudioConnectAccount
    let services: SkyStudioConnectServices

    struct Result {
        var note: SkyStudioDisconnectNote?
        /// The daily key's item is gone from this Mac (a refused delete keeps it, out of use).
        var removed: Bool
        /// A revoke Sky Studio did not confirm (the daily key's or the candidate's): remembered and said until a later connection.
        var revokeUnconfirmed: Bool
    }

    /// The daily key's half, after the candidate's (`candidateRevoke`: that key's own revoke, when it turned out committed).
    func run(candidateRevoke: SkyStudioConnectRevoke?) async -> Result {
        let generation = account.keyGeneration
        let origin = await services.keyOrigin()
        let read = await services.readKey()   // the user clicked: the keychain may ask
        guard account.keyGeneration == generation else {
            // A paste landed while the key was read: that key is the one in use now and stays.
            return Result(note: nil, removed: false, revokeUnconfirmed: candidateRevoke.map { !$0.stopped } ?? false)
        }
        var revoke: SkyStudioConnectRevoke?
        if origin == .origin(.connect) {
            if case .key(let key) = read { revoke = await services.api.revokeConnectKey(key) } else { revoke = .unreachable }
        }
        await SkyStudioConnectDisconnect.settled(account, pause: services.pause)
        var mark: String?
        if case .key(let key) = read { mark = SkyStudioConnectFlow.keyMark(key) }
        let removed = await account.removeStoredKey(expected: generation, mark: mark)
        let unconfirmed = (revoke.map { !$0.stopped && $0 != .notConnectKey } ?? false) || (candidateRevoke.map { !$0.stopped } ?? false)
        return Result(note: SkyStudioDisconnectNote(origin: origin, revoke: revoke, removed: removed, candidateRevoke: candidateRevoke),
                      removed: removed == .removed, revokeUnconfirmed: unconfirmed)
    }

    /// A committed candidate nobody wants (Disconnect, a paste, a superseded promote): revoked with its own Bearer; a revoke Sky
    /// Studio does not confirm is remembered, so Settings says it (with Open Sky Studio) until a later connection revokes it.
    static func revokeCommitted(_ key: String, services: SkyStudioConnectServices) async -> SkyStudioConnectRevoke {
        let revoke = await services.api.revokeConnectKey(key)
        if !revoke.stopped { services.exits.setRevokeUnconfirmed(true) }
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
