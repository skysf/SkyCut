import AppKit
import Foundation
import SystemConfiguration

// MARK: - One-click «Connect Sky Studio»: what the runner reaches outside itself
//
// What this owns (CONNECT0 Revision 2 §5, §6.1): the account port the runner promotes through (SkyStudioAccount in the App), the
// candidate item's store, and the services (the API, the install proof, the Mac's name, the browser, the clock, the daily key's
// origin and its read for Disconnect) with their production values. Checks and renders pass fakes: a fake Sky Studio, no keychain,
// no browser.
// Not this file: the attempt and the candidate's resolution (SkyStudioConnect).

/// What the runner needs from the account: SkyStudioAccount in the App, a fake in checks and renders.
@MainActor
protocol SkyStudioConnectAccount: AnyObject {
    /// The account's key generation now: an attempt captures it when it starts, and its promote expects it.
    var keyGeneration: Int { get }
    /// Account work in flight (the launch's look, an ask, Allow, a key change): the runner waits for it before a promote or a delete
    /// (in the runner: the account never waits, FREE1 round 5), so a read on its way never brings an old key back.
    var isBusy: Bool { get }
    /// One account operation: the confirmed key into the daily item (origin connect) and the candidate item deleted, in one executor
    /// job, only while the generation is `expected`; then a new generation, the stored /me and the caches dropped, /me asked.
    func promote(_ key: String, expected: Int, access: KeychainSecret.Access) async -> SkyStudioConnectPromote
    /// connect_revoked: the daily key was revoked at that commit too: a new generation, the stored /me dropped.
    func connectionEnded() async
    /// Disconnect's local half for the key it was meant for: deleted only while the generation is still `expected` (a key pasted
    /// since is never touched: `.superseded`); a refused delete takes the key out of daily use at once and remembers it by
    /// `mark` (the key's SHA-256, nil when it could not be read) for the next launch's retry, which deletes only that key.
    func removeStoredKey(expected: Int, mark: String?) async -> SkyStudioConnectRemove
    /// The runner's activity, for AI calls (SkyStudioAccount.aiReadiness, FREE1 round 5): a Connect or a Disconnect in progress is
    /// unsettled (account_checking), a candidate waiting for Allow… is the user's to open. The runner keeps the browser wait.
    func connectActivity(_ activity: SkyStudioConnectActivity)
}

/// What the Settings runner is doing, as AI calls see the account.
enum SkyStudioConnectActivity: Equatable, Sendable {
    case none
    /// starting, the browser wait, finishing, a confirm or cancel on its way, or a Disconnect: unsettled (bounded).
    case connecting
    /// The keychain asks before the candidate or the confirmed key can be saved, or macOS's dialog waits for the user after Allow…:
    /// only the user goes on (Codex on PR #604, finding 7: never account_checking for as long as a dialog waits).
    case needsPermission

    @MainActor
    static func of(phase: SkyStudioConnect.Phase, keychainDialog: Bool, resolving: Bool, disconnecting: Bool) -> Self {
        if keychainDialog { return .needsPermission }
        switch phase {
        case .needsPermission: return .needsPermission
        case .starting, .waiting, .finishing: return .connecting
        case .idle: return resolving || disconnecting ? .connecting : .none
        }
    }
}

/// The candidate item as the runner reaches it (the keychain in the App, a fake in checks).
struct SkyStudioConnectCandidateStore {
    var read: (_ interactive: Bool) async -> SkyStudioConnectCandidateItem.Read
    var write: (SkyStudioConnectCandidate, KeychainSecret.Access) async -> KeychainSecret.SaveResult
    var delete: () async -> Bool

    static let keychain = SkyStudioConnectCandidateStore(
        read: { await SkyStudioConnectCandidateItem.read(interactive: $0) },
        write: { await SkyStudioConnectCandidateItem.write($0, access: $1) },
        delete: { await SkyStudioConnectCandidateItem.delete() }
    )
}

/// Everything the runner reaches outside itself; checks and renders pass fakes (a fake Sky Studio, no keychain, no browser).
struct SkyStudioConnectServices {
    var api: SkyStudioAPI
    var installProof: () async -> SkyStudioConnectInstall.Answer
    var deviceName: () -> String
    var app: String
    var machineHash: String
    var open: @MainActor (URL) -> Bool
    var pause: (TimeInterval) async -> Void
    var now: () -> Date
    /// The daily key's origin (attributes only: no secret, no dialog).
    var keyOrigin: () async -> KeychainSecret.StoredOrigin
    /// The daily key for Disconnect's revoke: the user clicked, so the keychain may ask.
    var readKey: () async -> KeychainSecret.ReadResult
    var candidate: SkyStudioConnectCandidateStore
    /// Exits made durable before acting, and an unconfirmed revoke still to be told (no secrets).
    var exits: SkyStudioConnectExits

    @MainActor static func production() -> SkyStudioConnectServices {
        SkyStudioConnectServices(
            // No URL cache: a key or a verifier never lands in a disk cache (every answer is no-store anyway).
            api: SkyStudioAPI(session: SkyStudioAPI.uncachedSession),
            installProof: { await SkyStudioConnectInstall.proof() },
            deviceName: { SkyStudioConnectFlow.deviceName(SCDynamicStoreCopyComputerName(nil, nil) as String?) },
            app: SkyStudioConnectFlow.app(bundleIdentifier: Bundle.main.bundleIdentifier),
            machineHash: SkyStudioMachine.current ?? "",
            open: { NSWorkspace.shared.open($0) },
            pause: { try? await Task.sleep(for: .seconds($0)) },
            now: Date.init,
            keyOrigin: { await SkyStudioKey.cache.storedOrigin() },
            readKey: { await SkyStudioKey.cache.key() },
            candidate: .keychain,
            exits: .defaults(.standard)
        )
    }
}
