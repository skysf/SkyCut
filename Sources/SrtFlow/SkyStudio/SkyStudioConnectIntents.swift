import Foundation

// MARK: - One-click Connect: what the user last asked of an attempt, kept across restarts, in one order
//
// What this owns (Codex on PR #604, round 1 findings 2 and 5, round 2 findings 1 and 2): one durable, ordered record of what the
// user asked of a Connect attempt — written **before** SkyCut acts on it, whatever the keychain says about the candidate item —
// and the one rule that reads it. Every record gets the next number of one monotonic sequence: an attempt's start (`began`),
// Cancel while finishing (`cancel`), Disconnect or a paste (`disconnect`, for the attempt, or for whatever candidate is left when
// none is known: `anyAttempt`), and the attempt resolved (`done`: promoted, or ended). The user's latest action wins: the record
// with the highest number applies, never a precedence between kinds; an `anyAttempt` record applies only to an attempt that began
// before it. `done` is sticky: nothing later turns it back (a leftover item of a resolved attempt is deleted, never confirmed).
// Also a revoke Sky Studio did not confirm, still to be told in Settings until a later connection revokes that key. Only attempt
// ids (random, not secret), these words and numbers: never a key, a verifier or anything of the request.
// Not this file: acting on it (SkyStudioConnectResolver), the candidate item (SkyStudioConnectCandidate).

/// What a candidate's resolution follows now (SkyStudioConnectIntents.intent).
enum SkyStudioConnectIntent: Equatable, Sendable {
    /// Nothing asked: confirm it.
    case confirm
    /// Cancel while finishing: a cancel that comes too late (committed) promotes it.
    case cancel
    /// Disconnect or a paste: too late revokes it.
    case disconnect
    /// Resolved already (promoted, or ended): a leftover item of it is deleted, never confirmed again.
    case done
}

struct SkyStudioConnectIntents {
    /// Whatever candidate is found that began before the record (its item could not be read, or none was known, when the user
    /// asked).
    static let anyAttempt = "*"

    struct Record: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case began, cancel, disconnect, done }
        let seq: Int
        let attempt: String
        let kind: Kind
    }

    var load: @MainActor () -> [Record]
    var save: @MainActor ([Record]) -> Void
    var revokeUnconfirmed: @MainActor () -> Bool
    var setRevokeUnconfirmed: @MainActor (Bool) -> Void

    /// One more record, numbered after every record kept.
    @MainActor func record(_ attempt: String, _ kind: Record.Kind) {
        var all = load()
        all.append(Record(seq: (all.map(\.seq).max() ?? 0) + 1, attempt: attempt, kind: kind))
        save(all)
    }

    /// What `attempt`'s resolution follows now: `done` once recorded; else the latest Cancel or Disconnect for it, or for whatever
    /// was left after it began; else confirm.
    @MainActor func intent(for attempt: String) -> SkyStudioConnectIntent {
        let all = load()
        if all.contains(where: { $0.attempt == attempt && $0.kind == .done }) { return .done }
        let began = all.filter { $0.attempt == attempt && $0.kind == .began }.map(\.seq).min() ?? 0
        let asked = all.filter { record in
            switch record.kind {
            case .cancel: return record.attempt == attempt
            case .disconnect: return record.attempt == attempt || (record.attempt == Self.anyAttempt && record.seq > began)
            case .began, .done: return false
            }
        }
        switch asked.max(by: { $0.seq < $1.seq })?.kind {
        case .cancel?: return .cancel
        case .disconnect?: return .disconnect
        case .began?, .done?, nil: return .confirm
        }
    }

    /// The attempt's records (its candidate item is gone).
    @MainActor func clear(_ attempt: String) { save(load().filter { $0.attempt != attempt }) }

    /// Every record (no candidate item is left: nothing to protect).
    @MainActor func clearAll() { save([]) }

    /// The account's defaults in the App (identity-class names with the old prefix: docs/architecture/product-name.md).
    static func defaults(_ defaults: UserDefaults) -> SkyStudioConnectIntents {
        let recordsKey = "SrtFlow.skystudio.connectIntents.v1", revokeKey = "SrtFlow.skystudio.connectRevokeUnconfirmed.v1"
        return SkyStudioConnectIntents(
            load: { defaults.data(forKey: recordsKey).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? [] },
            save: { records in
                if records.isEmpty { defaults.removeObject(forKey: recordsKey) }
                else if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: recordsKey) }
            },
            revokeUnconfirmed: { defaults.bool(forKey: revokeKey) },
            setRevokeUnconfirmed: { $0 ? defaults.set(true, forKey: revokeKey) : defaults.removeObject(forKey: revokeKey) })
    }

    /// In memory (checks and renders).
    static func memory() -> SkyStudioConnectIntents {
        final class Store { var records: [Record] = []; var revoke = false }
        let store = Store()
        return SkyStudioConnectIntents(
            load: { store.records }, save: { store.records = $0 },
            revokeUnconfirmed: { store.revoke }, setRevokeUnconfirmed: { store.revoke = $0 })
    }
}
