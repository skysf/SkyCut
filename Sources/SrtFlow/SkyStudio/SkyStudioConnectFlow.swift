import CryptoKit
import Foundation
import Security

// MARK: - One-click «Connect Sky Studio»: the rules of one attempt (pure)
//
// What this owns (the contract: impl-briefs CONNECT0 Revision 1 §2, copied into Sky Studio's docs/agents/skycut-api.md
// «Connect»; docs/architecture/sky-studio-account.md "Connect"):
// - the verifier (32 random bytes, base64url, memory only) and its S256 challenge (RFC 7636);
// - the Mac's name as SkyCut sends it (the computer name, at most 40 characters, no control or bidi characters) and which app;
// - the only address SkyCut opens for a request: `<Sky Studio>/app/skycut/connect#<request_id>`, built from the API's own origin;
// - the code as SkyCut shows it (`482 913`);
// - how long a wait goes on (the server's latest deadline + the 2-minute pickup grace, then one last poll) and how fast it polls;
// - what each answer means: for the user (`SkyStudioConnectOutcome`, the line in Settings), for the key (confirm, revoke) and
//   after Disconnect (`SkyStudioDisconnectNote`).
// Not this file: HTTP (SkyStudioConnectAPI), the install credential (SkyStudioConnectInstall), the attempt (SkyStudioConnect),
// the keychain (KeychainSecret), the words (SkyStudioConnectSection).

/// One attempt's secret: the verifier stays in this SkyCut's memory (never stored, never logged); Sky Studio gets its challenge
/// at start and the verifier itself only in poll / cancel bodies, which are never redirected.
struct SkyStudioConnectSecret: Equatable, Sendable {
    let verifier: String
    var challenge: String { SkyStudioConnectFlow.challenge(for: verifier) }

    static func make() -> SkyStudioConnectSecret? {
        SkyStudioConnectFlow.randomBase64URL(byteCount: 32).map(SkyStudioConnectSecret.init(verifier:))
    }
}

/// Why an attempt ended without a connection: the orange line over the not-connected layout. Connect Sky Studio… stays the way out.
enum SkyStudioConnectOutcome: Equatable, Sendable {
    /// The link's 10 minutes ran out before Allow (410 connect_expired, or the wait ran past the deadline).
    case expired
    /// Deny in the browser (403 connect_denied).
    case denied
    /// 5 wrong codes on the Allow page (403 connect_locked).
    case locked
    /// Sky Studio could not be reached (at start, or until the end of the wait).
    case offline
    /// The account reached its key limit between Allow and the pickup (409 too_many_keys, `limit`).
    case tooManyKeys(Int)
    /// Anything else that stopped it: a lost answer (409 connect_used), a cancelled or unknown request, an answer SkyCut does not
    /// understand, a key Sky Studio revoked before it was confirmed.
    case didNotFinish
    /// The keychain refused to save the key or the install credential (its status).
    case keychainRefused(Int32)
    /// An older Sky Studio without Connect (start answered 401 invalid_key or 404): paste a key instead.
    case unavailable
    /// Too many starts from this Mac or network (429 too_many_attempts, `retry_after` in minutes, at least 1).
    case tooManyTries(minutes: Int)
    /// Sky Studio needs a newer SkyCut (426 upgrade_required): its message and the download page.
    case updateRequired(String, URL?)
}

/// One poll's answer, as the attempt acts on it.
enum SkyStudioConnectPoll: Equatable, Sendable {
    /// Not answered yet: the server's interval and how long the request still lives (its current deadline).
    case pending(interval: TimeInterval?, expiresIn: TimeInterval?)
    /// Allowed: the key, minted for this answer only, to be stored and confirmed within `confirmWithin` seconds.
    case approved(key: String, confirmWithin: TimeInterval)
    /// Polled too fast (429 slow_down): wait longer.
    case slowDown(interval: TimeInterval?)
    /// The end. `cancel`: a key may have been delivered and lost (connect_used, an answer SkyCut could not read): cancel revokes it.
    case ended(SkyStudioConnectOutcome, cancel: Bool)
    /// No answer (the network, or Sky Studio's own error): keep trying quietly.
    case unreachable
}

/// connect/confirm's answer for the delivered key.
enum SkyStudioConnectConfirm: Equatable, Sendable {
    /// Confirmed (idempotent; Sky Studio revoked this install's older Connect keys). Also a key Sky Studio says the web window
    /// made (409 not_connect_key): it works, it just has no Connect record.
    case confirmed
    /// 401 invalid_key or 410 connect_expired: the key is revoked, it never works.
    case dead
    /// Another refusal: not confirmed, and asking again would not change it.
    case refused
    /// The network or Sky Studio's own error: asking again may work.
    case unreachable
}

/// key/revoke's answer for the stored key.
enum SkyStudioConnectRevoke: Equatable, Sendable {
    case revoked
    /// 401 invalid_key: revoked already (by the window, or an earlier try): done.
    case alreadyRevoked
    /// 409 not_connect_key: the web window made it; nothing changes there, SkyCut removes it here only.
    case notConnectKey
    /// No answer: the key stays active in Sky Studio until this Mac's next confirmed connect revokes it, or the window does.
    case unreachable
}

/// What installing a Connect key came to (SkyStudioConnectAccount.installConnectedKey).
enum SkyStudioConnectInstalled: Equatable, Sendable {
    /// Stored with its origin, confirmed, adopted; /me asked.
    case connected
    /// The silent write was refused because the keychain would ask (or the user cancelled its dialog): Allow…
    case needsPermission
    case keychainRefused(Int32)
    /// Stored, but the confirm did not succeed (its answer): removed again, nothing connected.
    case notConfirmed(SkyStudioConnectConfirm)
    /// The account stayed busy (a check, an Allow…) past the bound.
    case busy
}

/// The line after Disconnect: what happened in Sky Studio and on this Mac, said apart.
enum SkyStudioDisconnectNote: Equatable, Sendable {
    /// A pasted key (or one the web window made): removed here, still works in Sky Studio.
    case stillWorksInSkyStudio
    /// A Connect key Sky Studio could not be asked to revoke: removed here, still active there until the next connect.
    case stillActiveThere
    /// The keychain refused the delete: still connected, try again (a revoke that already happened is not undone).
    case removeRefused(Int32)

    /// nil: nothing to say (a Connect key revoked in Sky Studio and removed here).
    init?(origin: KeychainSecret.Origin, revoke: SkyStudioConnectRevoke?, removeRefused: Int32?) {
        if let status = removeRefused {
            self = .removeRefused(status)
            return
        }
        switch (origin, revoke) {
        case (.connect, .revoked?), (.connect, .alreadyRevoked?): return nil
        case (.connect, .unreachable?), (.connect, nil): self = .stillActiveThere
        case (.connect, .notConnectKey?), (.paste, _): self = .stillWorksInSkyStudio
        }
    }
}

/// How long a wait goes on and how fast it polls. The server's deadline is followed as it moves (Allow extends it by at least
/// 2 minutes for the pickup); a Mac that cannot reach Sky Studio does not see that, so it keeps trying until the latest known
/// deadline plus that grace, then polls once more and cancels.
struct SkyStudioConnectWait: Equatable, Sendable {
    static let pickupGrace: TimeInterval = 120
    static let longestInterval: TimeInterval = 10
    /// Polls without an answer in a row before Settings says there is no connection (it keeps trying).
    static let offlineAfter = 3

    private(set) var deadline: Date
    private(set) var interval: TimeInterval
    private(set) var failuresInARow = 0

    init(started: Date, expiresIn: TimeInterval, interval: TimeInterval) {
        deadline = started.addingTimeInterval(max(0, expiresIn))
        self.interval = Self.clamped(interval)
    }

    var offline: Bool { failuresInARow >= Self.offlineAfter }

    func givesUp(at now: Date) -> Bool { now > deadline.addingTimeInterval(Self.pickupGrace) }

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
        static let tooManyKeys = "too_many_keys"
        static let slowDown = "slow_down"
        static let tooManyAttempts = "too_many_attempts"
        static let notConnectKey = "not_connect_key"
    }

    /// The Allow page's path on Sky Studio's site; the request id rides the fragment (never sent to a server).
    static let pagePath = "/app/skycut/connect"
    /// Sky Studio's key limit when a too_many_keys answer leaves out `limit`.
    static let defaultKeyLimit = 10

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

    /// A base64url token of 22…128 characters (request ids, install credentials): nothing that could change an address.
    static func isToken(_ text: String, length: ClosedRange<Int> = 22...128) -> Bool {
        length.contains(text.count) && text.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
        }
    }

    /// The confirmed mark for a key (SHA-256, hex): never the key, never part of it.
    static func keyMark(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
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

    /// A 6-digit code shown as `482 913`; other lengths in groups of three.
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

    /// connect/start failed: an old Sky Studio (401 invalid_key before the bearer check moved, or 404) offers paste.
    static func startOutcome(_ error: Error) -> SkyStudioConnectOutcome {
        guard let failure = error as? SkyStudioFailure else { return .didNotFinish }
        switch failure {
        case .server(let refusal) where refusal.status == 401 && refusal.code == SkyStudioServerError.invalidKey: return .unavailable
        case .server(let refusal) where refusal.status == 404: return .unavailable
        case .badAnswer(404): return .unavailable
        case .server(let refusal) where refusal.code == SkyStudioServerError.upgradeRequired:
            return .updateRequired(refusal.message, refusal.downloadURL)
        case .server(let refusal) where refusal.code == Code.tooManyAttempts:
            return .tooManyTries(minutes: minutes(refusal.fields["retry_after"]?.doubleValue ?? 60))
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
            case Code.tooManyKeys:
                return .ended(.tooManyKeys(refusal.fields["limit"]?.doubleValue.map { Int($0) } ?? defaultKeyLimit), cancel: false)
            case Code.expired: return .ended(.expired, cancel: false)
            case Code.cancelled, "not_found": return .ended(.didNotFinish, cancel: false)
            case Code.slowDown: return .slowDown(interval: refusal.fields["interval"]?.doubleValue)
            case SkyStudioServerError.upgradeRequired: return .ended(.updateRequired(refusal.message, refusal.downloadURL), cancel: false)
            default: return refusal.status >= 500 ? .unreachable : .ended(.didNotFinish, cancel: true)
            }
        }
    }

    /// connect/confirm failed (a 2xx is confirmed).
    static func confirm(_ failure: SkyStudioFailure) -> SkyStudioConnectConfirm {
        switch failure {
        case .network, .uploadFailed: return .unreachable
        case .badAnswer(let status): return status == 0 || status >= 500 ? .unreachable : .refused
        case .server(let refusal):
            if refusal.code == Code.notConnectKey { return .confirmed }
            if refusal.code == SkyStudioServerError.invalidKey || refusal.code == Code.expired { return .dead }
            return refusal.status >= 500 || refusal.status == 429 ? .unreachable : .refused
        }
    }

    /// key/revoke failed (a 2xx is revoked).
    static func revoke(_ failure: SkyStudioFailure) -> SkyStudioConnectRevoke {
        if case .server(let refusal) = failure {
            if refusal.code == Code.notConnectKey { return .notConnectKey }
            if refusal.code == SkyStudioServerError.invalidKey { return .alreadyRevoked }
        }
        return .unreachable
    }
}
