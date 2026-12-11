import Foundation

// MARK: - One-click «Connect Sky Studio»: what each answer means (pure)
//
// What this owns (CONNECT0 Revision 2 §2, §5): the answers the runner acts on — the line an attempt ends with
// (`SkyStudioConnectOutcome`), a poll, a confirm, a cancel, a revoke, a promote, Disconnect's local half and the note after it.
// Not this file: how an HTTP answer becomes one of these (SkyStudioConnectFlow, SkyStudioConnectAPI), acting on them (SkyStudioConnect).

/// Why an attempt ended without a connection: the orange line over the not-connected layout. Connect Sky Studio… stays the way out.
enum SkyStudioConnectOutcome: Equatable, Sendable {
    /// The link ran out before Allow (410 connect_expired, the wait ran past its deadline, or the confirm window passed).
    case expired
    /// Deny in the browser (403 connect_denied).
    case denied
    /// 5 wrong codes on the Allow page (403 connect_locked).
    case locked
    /// Sky Studio could not be reached (at start, or until the end of the wait).
    case offline
    /// The account is at its key limit (409 too_many_keys, `limit`).
    case tooManyKeys(Int)
    /// Anything else that stopped it: a lost answer (409 connect_used), a cancelled or unknown request, an answer SkyCut does not
    /// understand, a superseded attempt.
    case didNotFinish
    /// The keychain refused to keep the candidate or the install proof (its status).
    case keychainRefused(Int32)
    /// No one-click connect on this Sky Studio (start answered 401 invalid_key, 404, or 503 connect_unavailable): paste a key instead.
    case unavailable
    /// Too many starts from this Mac or network (429 too_many_attempts / rate_limited, `retry_after` in minutes, at least 1).
    case tooManyTries(minutes: Int)
    /// Sky Studio needs a newer SkyCut (426 upgrade_required): its message and the download page.
    case updateRequired(String, URL?)
    /// The confirm committed earlier, but that key was revoked since (410 connect_revoked): the connection ended.
    case connectionEnded
}

/// One poll's answer, as the attempt acts on it.
enum SkyStudioConnectPoll: Equatable, Sendable {
    /// Not answered yet: the server's interval and how long the request still lives (its current deadline).
    case pending(interval: TimeInterval?, expiresIn: TimeInterval?)
    /// Allowed: a candidate key, returned once; it authenticates nothing until connect/confirm succeeds.
    case approved(key: String, confirmWithin: TimeInterval)
    /// Polled too fast (429 slow_down): 2 s longer.
    case slowDown(interval: TimeInterval?)
    /// Wait this long, quietly (429 rate_limited, 503 retry_later: `retry_after`, at least 2 s).
    case wait(TimeInterval)
    /// The end. `cancel`: the request may still be open or a key delivered and lost: cancel with the verifier.
    case ended(SkyStudioConnectOutcome, cancel: Bool)
    /// No answer (the network, or Sky Studio's own error): keep trying quietly.
    case unreachable
}

/// connect/confirm's answer for the candidate.
enum SkyStudioConnectConfirm: Equatable, Sendable {
    /// Committed now, or earlier and still active (`repeat`): promote.
    case confirmed
    /// Committed earlier but revoked since (410 connect_revoked): delete the candidate; the connection ended.
    case revoked
    /// Ended without a commit (expired, cancelled, denied, locked, too many keys, not found): delete the candidate; the old
    /// connection is untouched.
    case ended(SkyStudioConnectOutcome)
    /// 426: this version may not activate it now. Whether an earlier confirm committed (its answer lost) is not known from this:
    /// the cancel's answer decides (SkyStudioConnectStep.cancelInstead).
    case upgradeRequired(String, URL?)
    /// No definite answer (the network, a 5xx, 503 retry_later, 429 rate_limited): the same candidate again, after `after` if given.
    case retry(after: TimeInterval?)
}

/// connect/cancel's answer (no version gate).
enum SkyStudioConnectCancel: Equatable, Sendable {
    /// This call ended the request (a delivered candidate is discarded).
    case cancelled
    /// Too late: it was confirmed. Promote (or, for Disconnect, revoke that key).
    case confirmed
    /// Committed earlier and revoked since: the candidate is gone, and the daily key may have gone with that commit.
    case revoked
    /// It had already ended without a commit (or there is no such request, and none committed for the candidate sent): nothing to do.
    case ended
    /// No definite answer: keep the intent and ask again later.
    case unreachable(after: TimeInterval?)
}

/// key/revoke's answer for the committed key (no version gate).
enum SkyStudioConnectRevoke: Equatable, Sendable {
    /// Revoked now, or already (a race after authentication).
    case revoked
    /// 401 invalid_key: revoked before (by the window, an earlier try): done.
    case alreadyRevoked
    /// 409 not_connect_key: the web window made it; nothing changes there, SkyCut removes it here only.
    case notConnectKey
    /// No definite answer: the key may still work in Sky Studio (worded as "did not confirm").
    case unreachable

    /// The key no longer works in Sky Studio (revoked now or before).
    var stopped: Bool { self == .revoked || self == .alreadyRevoked }
}

/// What promoting a confirmed candidate came to (SkyStudioConnectAccount.promote).
enum SkyStudioConnectPromote: Equatable, Sendable {
    /// The daily key is the confirmed one now (origin connect), the candidate item gone, a new generation, /me asked.
    case promoted
    /// The keychain asks before it can write the daily key: Allow… (the candidate item stays and holds the key).
    case needsPermission
    /// The account moved on (a Disconnect or a paste since the attempt started): the attempt is superseded.
    case stale
    case failed(Int32)
}

/// What Disconnect's local half came to (SkyStudioConnectAccount.removeStoredKey).
enum SkyStudioConnectRemove: Equatable, Sendable {
    case removed
    /// The keychain refused the delete: the key left daily use anyway and the delete is retried at the next launch.
    case refused(Int32)
    /// The key changed since Disconnect started (a paste): the new key is not touched.
    case superseded
}

/// The line after Disconnect: what happened in Sky Studio and on this Mac, said apart.
enum SkyStudioDisconnectNote: Equatable, Sendable {
    /// A pasted or legacy key (or one the web window made): removed here, still works in Sky Studio.
    case stillWorksInSkyStudio
    /// A Connect key Sky Studio did not confirm revoking (timeout, network, 5xx): removed here, may still work there.
    case revokeNotConfirmed
    /// The keychain refused the delete: SkyCut no longer uses the key and tries again (a revoke that happened is not undone).
    case removeRefused(Int32)

    /// nil: nothing to say (a Connect key revoked in Sky Studio and removed here).
    /// `candidateRevoke`: a committed candidate's own revoke (Disconnect while it was pending): unconfirmed, it is said too
    /// (Codex on PR #604, finding 5).
    init?(origin: KeychainSecret.StoredOrigin, revoke: SkyStudioConnectRevoke?, removed: SkyStudioConnectRemove,
          candidateRevoke: SkyStudioConnectRevoke? = nil) {
        if case .refused(let status) = removed {
            self = .removeRefused(status)
            return
        }
        if let candidateRevoke, !candidateRevoke.stopped {
            self = .revokeNotConfirmed
            return
        }
        if removed == .superseded { return nil }
        guard origin == .origin(.connect) else {
            self = .stillWorksInSkyStudio
            return
        }
        switch revoke {
        case .revoked?, .alreadyRevoked?: return nil
        case .notConnectKey?: self = .stillWorksInSkyStudio
        case .unreachable?, nil: self = .revokeNotConfirmed
        }
    }
}

/// What the runner does with a candidate's confirm or cancel answer (CONNECT0 Revision 2 §5's table), by the candidate's intent.
enum SkyStudioConnectStep: Equatable, Sendable {
    /// Confirmed: into the daily key (generation-checked).
    case promote
    /// A committed key nobody wants any more (Disconnect, a paste): key/revoke with it, then the item deleted.
    case revokeAndDelete
    /// Ended: the item deleted and this line (nil: none); the old connection is untouched.
    case delete(SkyStudioConnectOutcome?)
    /// connect_revoked: the item deleted; the daily key ended with that commit too.
    case connectionEnded
    /// 426 on confirm: never a delete on its own (an earlier confirm may have committed, its answer lost, the old key revoked). The
    /// intent turns to cancel (written first) and the cancel (exempt from the version gate) decides: cancelled or ended → the item
    /// deleted, the old key kept, this line; too late (committed) → promoted; no answer → the item kept and asked again (Not sure yet).
    case cancelInstead(SkyStudioConnectOutcome)
    /// No definite answer: the same candidate again (after `after` when Sky Studio said so).
    case askAgain(after: TimeInterval?)

    static func after(confirm answer: SkyStudioConnectConfirm, intent: SkyStudioConnectCandidate.Intent) -> Self {
        switch answer {
        case .confirmed: return intent == .disconnect ? .revokeAndDelete : .promote
        case .revoked: return .connectionEnded
        case .ended(let outcome): return .delete(outcome)
        case .upgradeRequired(let message, let download): return .cancelInstead(.updateRequired(message, download))
        case .retry(let after): return .askAgain(after: after)
        }
    }

    /// Too late to cancel (confirmed): Disconnect and a paste revoke that key; a Cancel promotes it (Connected, with Disconnect).
    static func after(cancel answer: SkyStudioConnectCancel, intent: SkyStudioConnectCandidate.Intent) -> Self {
        switch answer {
        case .cancelled, .ended: return .delete(nil)
        case .revoked: return .connectionEnded
        case .confirmed: return intent == .disconnect ? .revokeAndDelete : .promote
        case .unreachable(let after): return .askAgain(after: after)
        }
    }
}
