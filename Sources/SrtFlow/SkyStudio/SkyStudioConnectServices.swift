import AppKit
import Foundation
import SystemConfiguration

// MARK: - One-click «Connect Sky Studio»: what the runner reaches outside itself
//
// What this owns (CONNECT0 Revision 2 §5, §6.1): the account port the resolver promotes through (SkyStudioAccount in the App),
// the candidate item's store, and the services (the API, the install proof, the Mac's name, the browser, the clock, the daily
// key's origin, its content at an attempt's start and its read for Disconnect, the user's recorded intents) with their production
// values. Checks and renders pass fakes: a fake Sky Studio, no keychain, no browser.
// Not this file: the attempt (SkyStudioConnect), the candidate's resolution (SkyStudioConnectResolver).

/// What the runner needs from the account: SkyStudioAccount in the App, a fake in checks and renders.
@MainActor
protocol SkyStudioConnectAccount: AnyObject {
    /// Account work in flight (the launch's look, an ask, Allow, a key change): the runner waits for it before a promote or a delete
    /// (in the runner: the account never waits, FREE1 round 5), so a read on its way never brings an old key back.
    var isBusy: Bool { get }
    /// One account operation: the confirmed key into the daily item (origin connect) and the candidate item deleted while it holds
    /// `item`, in one executor job, only while the daily item still holds the candidate's `daily_before` (or this very key already:
    /// its own promote); then a new generation, the stored /me and the caches dropped, /me asked.
    func promote(_ candidate: SkyStudioConnectCandidate, item: KeychainSecret.Content, access: KeychainSecret.Access) async -> SkyStudioConnectPromote
    /// connect_revoked: the daily key was revoked at that commit too: a new generation, the stored /me dropped.
    func connectionEnded() async
    /// Disconnect's local half for the key it was meant for: deleted only while the item still holds `expected` (checked in the
    /// delete's keychain job: a key pasted since is never touched, `.superseded`); nil when the key could not be read (never
    /// deleted unverified). A refused delete takes the key out of daily use at once and remembers it by `mark` (the key's SHA-256,
    /// nil when it could not be read) for the next launch's retry, which deletes only that key.
    func removeStoredKey(expected: KeychainSecret.Content?, mark: String?) async -> SkyStudioConnectRemove
    /// That refused delete finished before an attempt records the daily item (silent, then from the click), so its launch retry
    /// can never make the attempt stale later (Codex on PR #604 round 3, finding 4): `.removed` once no marked key is left,
    /// `.stale` when a write came between and the mark is still there, `.failed` when the keychain refused again.
    func removeDeadKey(_ access: KeychainSecret.Access) async -> KeychainSecret.RemoveResult
    /// The runner's activity, for AI calls (SkyStudioAccount.aiReadiness, FREE1 round 5): a Connect or a Disconnect in progress is
    /// unsettled (account_checking), a candidate waiting for Allow… is the user's to open. The runner keeps the browser wait.
    func connectActivity(_ activity: SkyStudioConnectActivity)
}

/// What the Settings runner is doing, as AI calls see the account.
enum SkyStudioConnectActivity: Equatable, Sendable {
    case none
    /// starting, the browser wait, finishing, a confirm or cancel on its way, or a Disconnect: unsettled (bounded).
    case connecting
    /// The keychain asks before the candidate or the confirmed key can be saved (Allow…): only the user goes on. (macOS's dialog
    /// waiting after any interactive keychain call is KeychainDialogs, checked before everything else.)
    case needsPermission

    @MainActor
    static func of(phase: SkyStudioConnect.Phase, resolving: Bool, disconnecting: Bool) -> Self {
        switch phase {
        case .needsPermission: return .needsPermission
        case .starting, .waiting, .finishing: return .connecting
        case .idle: return resolving || disconnecting ? .connecting : .none
        }
    }
}

/// The candidate item as the resolver reaches it (the keychain in the App, a fake in checks): written once where none is, deleted
/// only while it holds what was read or written.
struct SkyStudioConnectCandidateStore {
    var read: (_ interactive: Bool) async -> SkyStudioConnectCandidateItem.Read
    var store: (SkyStudioConnectCandidate, KeychainSecret.Access) async -> KeychainSecret.SaveResult
    /// `.removed` once it is gone (or was expected absent and is); `.stale` when it holds something else (untouched). Silent in
    /// the background; interactive only from a Connect click (a resolved attempt's leftover: round 3, finding 5).
    var delete: (_ expecting: KeychainSecret.Content, KeychainSecret.Access) async -> KeychainSecret.RemoveResult

    static let keychain = SkyStudioConnectCandidateStore(
        read: { await SkyStudioConnectCandidateItem.read(interactive: $0) },
        store: { await SkyStudioConnectCandidateItem.store($0, access: $1) },
        delete: { await SkyStudioConnectCandidateItem.delete(expecting: $0, access: $1) }
    )
}

/// Everything the runner reaches outside itself; checks and renders pass fakes (a fake Sky Studio, no keychain, no browser).
struct SkyStudioConnectServices {
    var api: SkyStudioAPI
    var installProof: () async -> SkyStudioConnectInstall.Answer
    var deviceName: () -> String
    var app: String
    var machineHash: String
    /// The Allow page and the code: the default browser (SkyStudioConnectBrowser; a smoke identity's file instead).
    var open: @MainActor (URL, String) -> Bool
    var pause: (TimeInterval) async -> Void
    var now: () -> Date
    /// The daily key's origin (attributes only: no secret, no dialog), for the Disconnect tooltip.
    var keyOrigin: () async -> KeychainSecret.StoredOrigin
    /// What the daily item holds at an attempt's start (its `daily_before`); `.interactive` only from the user's Connect click.
    var dailyContent: (KeychainSecret.Access) async -> KeychainSecret.ContentRead
    /// The daily key and its origin, from one keychain job, for Disconnect: the user clicked, so the keychain may ask.
    var readKeyAndOrigin: () async -> (KeychainSecret.ReadResult, KeychainSecret.StoredOrigin)
    var candidate: SkyStudioConnectCandidateStore
    /// What the user asked of each attempt, in one order, recorded before acting; an unconfirmed revoke still to be told.
    var intents: SkyStudioConnectIntents

    @MainActor static func production() -> SkyStudioConnectServices {
        SkyStudioConnectServices(
            // No URL cache: a key or a verifier never lands in a disk cache (every answer is no-store anyway).
            api: SkyStudioAPI(session: SkyStudioAPI.uncachedSession),
            installProof: { await SkyStudioConnectInstall.proof() },
            deviceName: { SkyStudioConnectFlow.deviceName(SCDynamicStoreCopyComputerName(nil, nil) as String?) },
            app: SkyStudioConnectFlow.app(bundleIdentifier: Bundle.main.bundleIdentifier),
            machineHash: SkyStudioMachine.current ?? "",
            open: SkyStudioConnectBrowser.opener(environment: ProcessInfo.processInfo.environment,
                                                 bundleIdentifier: Bundle.main.bundleIdentifier),
            pause: { try? await Task.sleep(for: .seconds($0)) },
            now: Date.init,
            keyOrigin: { await SkyStudioKey.cache.storedOrigin() },
            dailyContent: { await SkyStudioKey.writes.content($0) },
            readKeyAndOrigin: { await SkyStudioKey.secret.readWithOrigin(.interactive) },
            candidate: .keychain,
            intents: .defaults(.standard)
        )
    }
}
