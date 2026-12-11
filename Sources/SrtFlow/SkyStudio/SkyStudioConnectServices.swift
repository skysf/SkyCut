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
    /// One account operation: the confirmed key into the daily item (origin connect) and the candidate item deleted, in one executor
    /// job, only while the generation is `expected`; then a new generation, the stored /me and the caches dropped, /me asked.
    func promote(_ key: String, expected: Int, access: KeychainSecret.Access) async -> SkyStudioConnectPromote
    /// connect_revoked: the daily key was revoked at that commit too: a new generation, the stored /me dropped.
    func connectionEnded() async
    /// Disconnect's local half: the daily item deleted; a refused delete takes the key out of daily use at once.
    func removeStoredKey() async -> SkyStudioConnectRemove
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
            candidate: .keychain
        )
    }
}
