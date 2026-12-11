import CryptoKit
import Foundation
import Security
import SrtFlowMCPKit

// MARK: - One-click «Connect Sky Studio»: the rules of one attempt (pure)
//
// What this owns (the contract: impl-briefs CONNECT0 Revision 2 §2, copied into Sky Studio's docs/agents/skycut-api.md «Connect»;
// docs/architecture/sky-studio-account.md "One-click Connect"):
// - the verifier (32 random bytes, base64url, memory and the candidate item only) and its S256 challenge (RFC 7636);
// - the Mac's name as SkyCut sends it (the computer name, at most 40 characters, no control or bidi characters) and which app;
// - the only address SkyCut opens for a request: `<Sky Studio>/app/skycut/connect#<request_id>`, built from the API's own origin;
// - the code as SkyCut shows it (`048 213`);
// - how long a wait goes on (the server's latest deadline, or the first one + at most 2 minutes when no Allow extension was seen,
//   then one last poll) and how fast it polls or retries (slow_down, retry_after, 2-4-8…60 s for confirm and cancel);
// - what each answer means (the answer types themselves: SkyStudioConnectAnswers).
// Not this file: HTTP (SkyStudioConnectAPI), the install proof (SkyStudioConnectInstall), the candidate item
// (SkyStudioConnectCandidate), the attempt (SkyStudioConnect), the keychain (KeychainSecret), the words (SkyStudioConnectSection).

/// One attempt's secret: the verifier stays in this SkyCut (memory, then the candidate item); Sky Studio gets its challenge at start
/// and the verifier itself only in poll / confirm / cancel bodies, which are never redirected.
struct SkyStudioConnectSecret: Equatable, Sendable {
    let verifier: String
    var challenge: String { SkyStudioConnectFlow.challenge(for: verifier) }

    static func make() -> SkyStudioConnectSecret? {
        SkyStudioConnectFlow.randomBase64URL(byteCount: 32).map(SkyStudioConnectSecret.init(verifier:))
    }
}

/// How long a wait goes on and how fast it polls. The server's deadline is followed as it moves (Allow extends it by at least
/// 2 minutes for the pickup). Without an extension seen — a Mac that cannot reach Sky Studio cannot see one — the wait goes on at
/// most 2 minutes past the first deadline; then one last poll and a cancel.
struct SkyStudioConnectWait: Equatable, Sendable {
    static let pickupGrace: TimeInterval = 120
    static let longestInterval: TimeInterval = 10
    /// Polls without an answer in a row before Settings says there is no connection (it keeps trying).
    static let offlineAfter = 3

    private let firstDeadline: Date
    private(set) var deadline: Date
    private(set) var interval: TimeInterval
    private(set) var failuresInARow = 0

    init(started: Date, expiresIn: TimeInterval, interval: TimeInterval) {
        firstDeadline = started.addingTimeInterval(max(0, expiresIn))
        deadline = firstDeadline
        self.interval = Self.clamped(interval)
    }

    var offline: Bool { failuresInARow >= Self.offlineAfter }
    /// An answer moved the deadline past the first one (Allow was clicked).
    var extended: Bool { deadline > firstDeadline.addingTimeInterval(1) }

    func givesUp(at now: Date) -> Bool {
        extended ? now > deadline : now > firstDeadline.addingTimeInterval(Self.pickupGrace)
    }

    mutating func pending(interval: TimeInterval?, expiresIn: TimeInterval?, now: Date) {
        failuresInARow = 0
        if let interval { self.interval = Self.clamped(interval) }
        if let expiresIn { deadline = max(deadline, now.addingTimeInterval(max(0, expiresIn))) }
    }

    /// 429 slow_down: 2 s more (or the server's interval when longer), at most 10 s.
    mutating func slowDown(_ server: TimeInterval?) {
        failuresInARow = 0
        interval = min(Self.longestInterval, max(interval + 2, server ?? 0))
    }

    mutating func failed() { failuresInARow += 1 }

    private static func clamped(_ interval: TimeInterval) -> TimeInterval {
        interval.isFinite ? min(longestInterval, max(1, interval)) : 2
    }
}

enum SkyStudioConnectFlow {
    /// The contract's error codes SkyCut acts on (Sky Studio's `error.code`).
    enum Code {
        static let denied = "connect_denied"
        static let locked = "connect_locked"
        static let used = "connect_used"
        static let expired = "connect_expired"
        static let cancelled = "connect_cancelled"
        static let revoked = "connect_revoked"
        static let unavailable = "connect_unavailable"
        static let tooManyKeys = "too_many_keys"
        static let slowDown = "slow_down"
        static let rateLimited = "rate_limited"
        static let retryLater = "retry_later"
        static let tooManyAttempts = "too_many_attempts"
        static let notConnectKey = "not_connect_key"
        static let notFound = "not_found"
    }

    /// The Allow page's path on Sky Studio's site; the request id rides the fragment (never sent to a server).
    static let pagePath = "/app/skycut/connect"
    /// Sky Studio's key limit when a too_many_keys answer leaves out `limit`.
    static let defaultKeyLimit = 10
    /// Confirm or cancel tries without a definite answer before Settings says "Not sure yet" (they go on).
    static let notSureAfter = 3

    // MARK: Secrets

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `byteCount` bytes from the system's CSPRNG, base64url; nil if it fails (never a weaker source).
    static func randomBase64URL(byteCount: Int) -> String? {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else { return nil }
        return base64URL(Data(bytes))
    }

    /// A base64url token of 22…128 characters (request ids, proofs): nothing that could change an address.
    static func isToken(_ text: String, length: ClosedRange<Int> = 22...128) -> Bool {
        length.contains(text.count) && text.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
        }
    }

    /// A key's identity without the key (SHA-256, hex): the dead-key mark, never the key, never part of it.
    static func keyMark(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The launch's retry of a delete Disconnect could not do, by the mark it left (`unknownMark`: the key could not be read then)
    /// and what the item holds now: delete only the very key Disconnect meant; a key stored since is the one in use (forget the
    /// mark); unreadable, or a key SkyCut cannot tell apart, stays out of use until the next launch (Codex on PR #604, finding 3).
    enum DeadKeyStep: Equatable, Sendable { case delete, forget, keep }
    static let unknownMark = "?"

    static func deadKeyStep(mark: String, stored: KeychainSecret.ReadResult) -> DeadKeyStep {
        switch stored {
        case .missing: return .forget
        case .key(let key) where mark != unknownMark: return keyMark(key) == mark ? .delete : .forget
        case .key, .needsPermission, .slow, .failed: return .keep
        }
    }

    // MARK: What SkyCut sends and shows

    /// The computer name as Sky Studio names the key with it: whitespace folded, control and bidi characters dropped, at most 40
    /// characters (and 40 code points); "Mac" when nothing is left. Sky Studio applies the same rule again.
    static func deviceName(_ raw: String?) -> String {
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: (raw ?? "").unicodeScalars.filter { !isHidden($0) })
        let folded = String(kept).split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        var name = ""
        var scalars = 0
        for character in folded {
            let count = character.unicodeScalars.count
            guard name.count < 40, scalars + count <= 40 else { break }
            name.append(character)
            scalars += count
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Mac" : name
    }

    /// Control and bidi characters; whitespace (a tab, a line break) is not hidden: it separates words and is folded.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace { return false }
        if scalar.properties.generalCategory == .control { return true }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return true
        default: return false
        }
    }

    /// `beta` for SkyCut Beta (its bundle id ends in `.beta`), `release` otherwise.
    static func app(bundleIdentifier: String?) -> String {
        bundleIdentifier?.hasSuffix(".beta") == true ? "beta" : "release"
    }

    /// A 6-digit code (leading zeros kept) shown as `048 213`; other lengths in groups of three.
    static func displayCode(_ code: String) -> String {
        var groups: [String] = []
        var rest = Substring(code)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(3)))
            rest = rest.dropFirst(3)
        }
        return groups.joined(separator: " ")
    }

    static func isUserCode(_ text: String) -> Bool {
        (4...12).contains(text.count) && text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }

    /// Whole minutes for "The link works for N minutes." (at least 1).
    static func minutes(_ seconds: TimeInterval) -> Int {
        seconds.isFinite ? max(1, Int((seconds / 60).rounded(.up))) : 10
    }

    /// The pause before confirm or cancel is asked again: 2, 4, 8 … 60 s (`after`, Sky Studio's retry_after, when longer).
    static func backoff(round: Int, after: TimeInterval? = nil) -> TimeInterval {
        let doubling = min(60, 2 * pow(2, Double(max(0, min(round, 6)))))
        return max(doubling, min(60, after ?? 0))
    }

    // MARK: The only address SkyCut opens

    /// The Allow page for `requestID` on the API's own origin: `https://skystudioai.com/app/skycut/connect#<id>` for the
    /// production API, the same scheme, host and port for a loopback test server. nil for anything else.
    static func expectedVerificationURL(requestID: String, base: URL) -> String? {
        guard isToken(requestID), let parts = URLComponents(url: base, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil
        else { return nil }
        guard scheme == "https" || (scheme == "http" && SkyStudioAPI.isLoopback(host)) else { return nil }
        let port = parts.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)\(pagePath)#\(requestID)"
    }

    /// The server's `verification_url` only when it is exactly the expected address for this request (another id, scheme, host,
    /// port, path, user info or a `javascript:` address is refused): SkyCut never opens anything else.
    static func verificationURL(_ text: String, requestID: String, base: URL) -> URL? {
        guard let expected = expectedVerificationURL(requestID: requestID, base: base), text == expected else { return nil }
        return URL(string: expected)
    }

    // MARK: What an answer means

    /// connect/start failed: no one-click connect on this Sky Studio (an older server's 401 invalid_key or 404, or 503
    /// connect_unavailable) offers paste.
    static func startOutcome(_ error: Error) -> SkyStudioConnectOutcome {
        guard let failure = error as? SkyStudioFailure else { return .didNotFinish }
        switch failure {
        case .server(let refusal) where refusal.status == 401 && refusal.code == SkyStudioServerError.invalidKey: return .unavailable
        case .server(let refusal) where refusal.status == 404 || refusal.code == Code.unavailable: return .unavailable
        case .badAnswer(404): return .unavailable
        case .server(let refusal) where refusal.code == SkyStudioServerError.upgradeRequired:
            return .updateRequired(refusal.message, refusal.downloadURL)
        case .server(let refusal) where refusal.code == Code.tooManyAttempts || refusal.code == Code.rateLimited:
            return .tooManyTries(minutes: minutes(retryAfter(refusal) ?? 60))
        case .network: return .offline
        case .server, .badAnswer, .uploadFailed: return .didNotFinish
        }
    }

    /// connect/poll failed (a 2xx is read by the API).
    static func poll(_ failure: SkyStudioFailure) -> SkyStudioConnectPoll {
        switch failure {
        case .network, .uploadFailed: return .unreachable
        case .badAnswer(let status): return status == 0 || status >= 500 ? .unreachable : .ended(.didNotFinish, cancel: true)
        case .server(let refusal):
            switch refusal.code {
            case Code.denied: return .ended(.denied, cancel: false)
            case Code.locked: return .ended(.locked, cancel: false)
            case Code.used: return .ended(.didNotFinish, cancel: true)
            case Code.tooManyKeys: return .ended(.tooManyKeys(limit(refusal)), cancel: false)
            case Code.expired: return .ended(.expired, cancel: false)
            case Code.cancelled, Code.notFound: return .ended(.didNotFinish, cancel: false)
            case Code.slowDown: return .slowDown(interval: refusal.fields["interval"]?.doubleValue)
            case Code.rateLimited, Code.retryLater: return .wait(max(2, retryAfter(refusal) ?? 2))
            case SkyStudioServerError.upgradeRequired: return .ended(.updateRequired(refusal.message, refusal.downloadURL), cancel: true)
            default: return refusal.status >= 500 ? .unreachable : .ended(.didNotFinish, cancel: true)
            }
        }
    }

    /// connect/confirm failed (a 2xx is read by the API). Only the contract's own answers end the candidate; everything else —
    /// the network, a 5xx, a refused redirect, a page that is not Sky Studio's answer, a code SkyCut does not know — is no answer:
    /// the candidate is kept and asked again (its first confirm may have committed: Codex on PR #604, finding 4).
    static func confirm(_ failure: SkyStudioFailure) -> SkyStudioConnectConfirm {
        switch failure {
        case .network, .uploadFailed, .badAnswer: return .retry(after: nil)
        case .server(let refusal) where refusal.status >= 500:
            return .retry(after: retryAfter(refusal))   // a server error is never definite, whatever code it carries
        case .server(let refusal):
            switch refusal.code {
            case Code.revoked: return .revoked
            case Code.expired: return .ended(.expired)
            case Code.cancelled, Code.notFound: return .ended(.didNotFinish)
            case Code.denied: return .ended(.denied)
            case Code.locked: return .ended(.locked)
            case Code.tooManyKeys: return .ended(.tooManyKeys(limit(refusal)))
            case SkyStudioServerError.upgradeRequired: return .upgradeRequired(refusal.message, refusal.downloadURL)
            case Code.retryLater, Code.rateLimited: return .retry(after: retryAfter(refusal))
            default: return .retry(after: nil)
            }
        }
    }

    /// connect/cancel failed. Only Sky Studio's 404 `not_found` is definite (no such request, and none committed for the candidate
    /// sent along); everything else is no answer and the intent is kept for later.
    static func cancel(_ failure: SkyStudioFailure) -> SkyStudioConnectCancel {
        if case .server(let refusal) = failure {
            return refusal.status == 404 && refusal.code == Code.notFound ? .ended : .unreachable(after: retryAfter(refusal))
        }
        return .unreachable(after: nil)
    }

    /// The statuses of a request that ended without a commit: a cancel that finds one of these changes nothing more.
    static let endedStatuses: Set<String> = ["cancelled", "expired", "denied", "locked", "failed"]

    /// connect/cancel's 200 (`{cancelled, status}`): this call ended it; too late (committed, its key active: `confirmed`); committed
    /// and revoked since (`revoked`: the daily key may have gone with it); ended before without a commit. Any other body is no answer.
    static func cancel(answer: JSONValue?) -> SkyStudioConnectCancel {
        guard let answer else { return .unreachable(after: nil) }
        if answer["cancelled"]?.boolValue == true { return .cancelled }
        switch answer["status"]?.stringValue {
        case "confirmed"?: return .confirmed
        case "revoked"?: return .revoked
        case let status? where endedStatuses.contains(status): return .ended
        default: return .unreachable(after: nil)
        }
    }

    /// key/revoke failed (a 2xx is revoked only with `revoked: true`, read by the API); a server error is never definite.
    static func revoke(_ failure: SkyStudioFailure) -> SkyStudioConnectRevoke {
        if case .server(let refusal) = failure, refusal.status < 500 {
            if refusal.code == Code.notConnectKey { return .notConnectKey }
            if refusal.code == SkyStudioServerError.invalidKey { return .alreadyRevoked }
        }
        return .unreachable
    }

    private static func retryAfter(_ refusal: SkyStudioServerError) -> TimeInterval? { refusal.fields["retry_after"]?.doubleValue }

    private static func limit(_ refusal: SkyStudioServerError) -> Int {
        refusal.fields["limit"]?.doubleValue.map { Int($0) } ?? defaultKeyLimit
    }
}
