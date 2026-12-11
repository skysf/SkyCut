import AppKit
import Foundation

// MARK: - One-click Connect: where the Allow page goes
//
// What this owns (CONNECT0 Revision 2 §6.1; the real smoke of PR #604): the opener Connect's production services use — the default
// browser at the request's checked address, from the user's click — or, only in the isolated smoke identity (a bundle id ending in
// `.skystudiosmoke`, the same gate as the smoke key hook in SkyStudioAccount.start) with SRTFLOW_SMOKE_CONNECT_URL_FILE set to an
// absolute path, a small JSON file `{"verification_url", "user_code"}` written there instead, so a smoke can open the page itself
// and no browser ever comes forward. Release, Beta and any other bundle id ignore the variable.
// Not this file: which address may be opened (SkyStudioConnectFlow.verificationURL), when (SkyStudioConnect).

enum SkyStudioConnectBrowser {
    static let urlFileKey = "SRTFLOW_SMOKE_CONNECT_URL_FILE"

    /// The smoke's file, or nil: only the `.skystudiosmoke` identity, only an absolute path.
    static func sinkFile(environment: [String: String], bundleIdentifier: String?) -> URL? {
        guard bundleIdentifier?.hasSuffix(".skystudiosmoke") == true, let path = environment[urlFileKey], path.hasPrefix("/") else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }

    /// The production opener: the smoke's file when its gate is open, else the default browser.
    @MainActor static func opener(environment: [String: String], bundleIdentifier: String?) -> @MainActor (URL, String) -> Bool {
        if let file = sinkFile(environment: environment, bundleIdentifier: bundleIdentifier) {
            return { url, code in write(url, code: code, to: file) }
        }
        return { url, _ in NSWorkspace.shared.open(url) }
    }

    /// The page and the code as JSON, readable by this user only (the code is short-lived but still the user's).
    static func write(_ url: URL, code: String, to file: URL) -> Bool {
        let record: [String: String] = ["verification_url": url.absoluteString, "user_code": code]
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return false }
        do {
            try data.write(to: file, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch {
            return false
        }
    }
}
