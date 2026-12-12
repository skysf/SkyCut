import Foundation

// MARK: - Whether macOS's keychain dialog may be waiting for the user now
//
// What this owns (Codex on PR #604 round 2, finding 8 and note 2): one process-wide count of interactive keychain calls running in
// the keychain executor (KeychainSecret marks every native call it makes in the interactive tier, whatever asked for it: the
// account's Allow…, the Connect runner's write, read or promote, Disconnect's key read, the install proof at start, a paste's
// save). While it is above zero macOS may be showing its dialog, so account-dependent AI calls answer the keychain reason instead
// of account_checking (SkyStudioAccount.aiReadiness), and that wins over `checking` from work the dialog may be blocking (a /me
// read queued behind it in the same executor). Silent calls never count: they cannot show a dialog.
// Not this file: which calls are interactive (their callers), the native calls (KeychainNative).

enum KeychainDialogs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var running = 0

    /// An interactive keychain call is running: macOS may be showing its dialog.
    static var mayBeOpen: Bool { lock.withLock { running > 0 } }

    /// Around one interactive native call (KeychainSecret), or a check's stand-in for one.
    static func during<T>(_ call: () -> T) -> T {
        lock.withLock { running += 1 }
        defer { lock.withLock { running -= 1 } }
        return call()
    }

    /// The same, for a check's fake that waits asynchronously the way macOS's dialog does.
    static func during<T>(_ call: () async -> T) async -> T {
        lock.withLock { running += 1 }
        defer { lock.withLock { running -= 1 } }
        return await call()
    }
}
