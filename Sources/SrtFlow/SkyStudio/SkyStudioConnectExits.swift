import Foundation

// MARK: - One-click Connect: what a candidate may still become, kept across restarts
//
// What this owns (Codex on PR #604, findings 2 and 5): the user's Cancel, Disconnect or paste made durable **before** SkyCut acts
// on a candidate — bound to that attempt's id, or to whatever candidate is left when its item could not be read (`anyAttempt`) —
// so a keychain that refuses the candidate's own intent write can never let a restart confirm and re-attach that key; an attempt
// already promoted (a leftover item of it is deleted, never confirmed again); and a revoke Sky Studio did not confirm, still to
// be told in Settings until a later connection revokes that key. Only attempt ids (random, not secret) and these words: never a
// key, a verifier or anything of the request.
// Not this file: deciding (SkyStudioConnect), the candidate item (SkyStudioConnectCandidate).

enum SkyStudioConnectExit: String, Sendable {
    /// Cancel while finishing: too late (committed) promotes it.
    case cancel
    /// Disconnect or a paste: too late revokes it.
    case disconnect
    /// Promoted already: a leftover item of it is garbage (deleted, never confirmed).
    case done

    /// The exit a user's intent makes durable (Cancel while finishing, Disconnect, a paste); none for confirm.
    init?(_ intent: SkyStudioConnectCandidate.Intent) {
        switch intent {
        case .confirm: return nil
        case .cancel: self = .cancel
        case .disconnect: self = .disconnect
        }
    }

    /// The stronger of two: what the user asked last can only make a candidate do less (disconnect > cancel > confirm).
    func raised(_ intent: SkyStudioConnectCandidate.Intent) -> SkyStudioConnectCandidate.Intent {
        switch self {
        case .disconnect: return .disconnect
        case .cancel: return intent == .disconnect ? .disconnect : .cancel
        case .done: return intent
        }
    }
}

struct SkyStudioConnectExits {
    /// Whatever candidate is found while its item could not be read when the user asked.
    static let anyAttempt = "*"

    var read: @MainActor (_ attempt: String) -> SkyStudioConnectExit?
    var record: @MainActor (_ attempt: String, _ exit: SkyStudioConnectExit) -> Void
    var clear: @MainActor (_ attempt: String) -> Void
    var clearAll: @MainActor () -> Void
    var revokeUnconfirmed: @MainActor () -> Bool
    var setRevokeUnconfirmed: @MainActor (Bool) -> Void

    /// The exit that applies to `attempt`: its own, else one recorded for whatever was left.
    @MainActor func exit(for attempt: String) -> SkyStudioConnectExit? {
        read(attempt) ?? read(Self.anyAttempt)
    }

    /// A candidate found in its item, as its exit leaves it: its intent raised by a recorded Cancel or Disconnect; `garbage` when its
    /// attempt was promoted already (the item is deleted, never confirmed again).
    @MainActor func adopted(_ found: SkyStudioConnectCandidate) -> (candidate: SkyStudioConnectCandidate, garbage: Bool) {
        var candidate = found
        let exit = exit(for: candidate.attempt)
        if let exit, exit != .done { candidate.intent = exit.raised(candidate.intent) }
        return (candidate, exit == .done)
    }

    /// The account's defaults in the App (identity-class names with the old prefix: docs/architecture/product-name.md).
    static func defaults(_ defaults: UserDefaults) -> SkyStudioConnectExits {
        let exitsKey = "SrtFlow.skystudio.connectExits.v1", revokeKey = "SrtFlow.skystudio.connectRevokeUnconfirmed.v1"
        func load() -> [String: String] { defaults.dictionary(forKey: exitsKey) as? [String: String] ?? [:] }
        return SkyStudioConnectExits(
            read: { load()[$0].flatMap(SkyStudioConnectExit.init(rawValue:)) },
            record: { attempt, exit in var all = load(); all[attempt] = exit.rawValue; defaults.set(all, forKey: exitsKey) },
            clear: { attempt in var all = load(); all[attempt] = nil; defaults.set(all, forKey: exitsKey) },
            clearAll: { defaults.removeObject(forKey: exitsKey) },
            revokeUnconfirmed: { defaults.bool(forKey: revokeKey) },
            setRevokeUnconfirmed: { $0 ? defaults.set(true, forKey: revokeKey) : defaults.removeObject(forKey: revokeKey) })
    }

    /// In memory (checks and renders).
    static func memory() -> SkyStudioConnectExits {
        final class Store { var exits: [String: SkyStudioConnectExit] = [:]; var revoke = false }
        let store = Store()
        return SkyStudioConnectExits(
            read: { store.exits[$0] }, record: { store.exits[$0] = $1 }, clear: { store.exits[$0] = nil },
            clearAll: { store.exits = [:] }, revokeUnconfirmed: { store.revoke }, setRevokeUnconfirmed: { store.revoke = $0 })
    }
}
